import AppKit

enum PaneStatus: String {
    case running, waiting, done

    var urgency: Int {
        switch self {
        case .waiting: 3
        case .running: 2
        case .done: 1
        }
    }

    var color: NSColor {
        switch self {
        case .waiting: Theme.accent
        case .running: Theme.prefix
        case .done: Theme.done
        }
    }
}

// The first waiting pane after `index` (wrapping around, `index` itself last), or nil.
func nextWaiting(in statuses: [PaneStatus?], after index: Int) -> Int? {
    let count = statuses.count
    guard count > 0 else { return nil }
    return (1...count).lazy.map { (index + $0 + count) % count }.first { statuses[$0] == .waiting }
}

extension WindowView {

    func pane(id: Int) -> (tab: PaneContainerView, pane: TerminalView)? {
        anyPane(id: id).flatMap { tab, pane in (pane as? TerminalView).map { (tab, $0) } }
    }

    // A terminal or browser pane.
    func anyPane(id: Int) -> (tab: PaneContainerView, pane: NSView)? {
        for tab in tabs {
            if let pane = tab.allPanes.first(where: { PaneContainerView.id(of: $0) == id }) { return (tab, pane) }
        }
        return nil
    }

    // To the window holding the calling pane; any window can say there's no such pane.
    static func route(_ request: Request, reply: @escaping @Sendable (Response) -> Void) {
        let owner = all.first { $0.anyPane(id: request.pane ?? 0) != nil }
        guard let view = owner ?? all.first else { return reply(.failure("saltty has no window")) }
        view.handleControl(request, reply: reply)
    }

    func handleControl(_ request: Request, reply: @escaping @Sendable (Response) -> Void) {
        guard ["browser", "review"].contains(request.cmd) else { return reply(handleControl(request)) }
        guard let id = request.pane, let (tab, target) = anyPane(id: id) else { return reply(.failure("no pane given")) }
        let args = request.args
        if request.cmd == "review" {
            guard let url = Review.url(for: args["cwd"] ?? "") else { return reply(.failure("not in a git repository")) }
            let hasBrowser = tab.allPanes.contains { $0 is BrowserPane }
            let spot = hasBrowser ? nil : self.spot("auto", for: target, in: tab)
            let browser = tab.openReview(url, beside: spot?.pane ?? target, split: spot?.direction)
            if spot?.crowded == true { tab.apply(.grid) }
            return reply(Response(ok: true, pane: browser.id, text: "%\(browser.id) reviewing \(url.path)"))
        }
        if args["action"] == "open" {
            guard let url = args["url"].flatMap(URL.init(string:)) else { return reply(.failure("not a URL")) }
            // The tab's first browser pane is placed like `--split auto`.
            let split = args["split"] ?? (tab.allPanes.contains { $0 is BrowserPane } ? nil : "auto")
            var spot: (pane: NSView, direction: Direction, crowded: Bool)?
            if let split {
                spot = self.spot(split, for: target, in: tab)
                guard spot != nil else { return reply(.failure("split must be left, right, up, down or auto")) }
            }
            let caller = args["caller"].flatMap { Int($0) }
            let profile = args["profile"] ?? Settings.load().profile(forClaudeDir: args["config"])
            let owned = tab.allPanes.lazy.compactMap { $0 as? BrowserPane }.first { $0.tab(of: caller) != nil && $0.profile == profile }
            let reuse = target as? BrowserPane ?? owned ?? tab.focusedPane as? BrowserPane
            let browser = tab.openBrowser(
                url, beside: spot?.pane ?? target, split: spot?.direction, in: reuse,
                replace: args["replace"] != nil, owner: caller, new: args["new"] != nil, profile: profile)
            if spot?.crowded == true { tab.apply(.grid) }
            let page = browser.page
            let end = page.beginCommand()
            return page.whenLoaded {
                end()
                reply(Response(ok: true, pane: browser.id, text: "%\(browser.id) \(page.url?.absoluteString ?? url.absoluteString)"))
            }
        }
        guard let browser = target as? BrowserPane ?? tab.allPanes.lazy.compactMap({ $0 as? BrowserPane }).first else {
            return reply(.failure("no browser pane in this tab; run `saltty browser open <url>` first"))
        }
        browser.perform(args, reply: reply)
    }

    func handleControl(_ request: Request) -> Response {
        if request.cmd == "ping" { return .success }
        if request.cmd == "mirror-screenshot" {
            guard let png = MirrorGuest.shared?.screenshot(), (try? png.write(to: URL(filePath: request.args["path"] ?? ""))) != nil else {
                return .failure("no picture")
            }
            return .success
        }
        // Lets an agent use a mirrored saltty with real keys and clicks, while the user watches.
        if request.cmd == "mirror-input" {
            guard let guest = MirrorGuest.shared, let input = try? JSONDecoder().decode(MirrorInput.self, from: Data((request.args["input"] ?? "").utf8)) else {
                return .failure("needs a mirrored saltty and a MirrorInput")
            }
            guest.act(input)
            return .success
        }
        guard let id = request.pane else { return .failure("no pane given") }
        if ["resize", "move", "even", "grid"].contains(request.cmd) { return arrange(id, request) }
        if request.cmd == "close" {
            guard let (tab, pane) = anyPane(id: id) else { return .failure("no pane \(id)") }
            tab.close(pane, confirm: false, record: false)
            return .success
        }
        guard let (tab, pane) = pane(id: id) else { return .failure("no pane \(id)") }
        let args = request.args
        switch request.cmd {
        case "set-status":
            let name = args["status"] ?? ""
            guard name == "clear" || PaneStatus(rawValue: name) != nil else {
                return .failure("status must be running, waiting, done or clear")
            }
            pane.status = PaneStatus(rawValue: name)
            pane.agentSession = name == "clear" ? nil : CLI.plainSessionID(args["session"]) ?? pane.agentSession
            WindowView.scheduleSave(reason: "agent \(name)")
            return .success
        case "notify":
            let visible = NSApp.isActive && tab.window?.isKeyWindow == true && tab.focused === pane && !tab.isHidden
            if !visible { notify(title: args["title"] ?? "", body: args["body"] ?? "") }
            return .success
        case "split":
            guard let spot = spot(args["direction"], for: pane, in: tab, fallback: args["fallback"]) else {
                return .failure("direction must be left, right, up, down or auto")
            }
            guard let new = tab.split(
                spot.pane, spot.direction, cwd: args["cwd"], command: args["command"], focus: args["focus"] != nil, even: true, from: pane
            ) else {
                return .failure("cannot split")
            }
            if spot.crowded { tab.apply(.grid) }
            return Response(ok: true, pane: new.id)
        case "focus":
            guard let direction = Direction(name: args["direction"] ?? "") else {
                return .failure("direction must be left, right, up or down")
            }
            // A background pane must not take the user's focus.
            if tab.focusedPane === pane { tab.focus(direction, atEdge: settings.paneEdge) }
            return .success
        case "nav":
            pane.takesNavKeys = args["nav"] == "on"
            return .success
        case "pane-info":
            return Response(ok: true, pane: pane.id, tab: tab.id)
        case "list-panes":
            let id = args["tab"].flatMap { Int($0) }
            guard let listed = id.map({ id in Self.all.flatMap(\.tabs).first { $0.id == id } }) ?? tab else { return .failure("no tab \(id ?? 0)") }
            return Response(ok: true, panes: listed.panes.map(\.id))
        case "set-title":
            pane.title = args["title"]
            return .success
        case "panes":
            return Response(ok: true, tab: tab.id, text: tab.describe(caller: caller(args)))
        case "rewind":
            let snapshots = Recorder.snapshots(of: tab)
            if args["action"] == "list" { return Response(ok: true, text: describeMoments(snapshots)) }
            guard let n = args["n"].flatMap(Int.init), snapshots.indices.contains(n - 1) else { return .failure("no moment \(args["n"] ?? "")") }
            return Response(ok: true, text: describeMoment(snapshots[n - 1]))
        case "worktrees":
            guard let dir = pane.pwd, let worktrees = listWorktrees(in: dir) else { return .failure("not in a git repository") }
            return Response(ok: true, text: describe(worktrees))
        case "mirror":
            guard let path = args["path"], FileManager.default.isExecutableFile(atPath: path) else { return .failure("not a program: \(args["path"] ?? "")") }
            guard let spot = spot("auto", for: pane, in: tab) else { return .failure("no room") }
            let mirror = tab.openMirror(URL(filePath: path), beside: spot.pane, spot.direction)
            return Response(ok: true, pane: mirror.id, text: "%\(mirror.id) mirroring \(path)")
        case "send-keys":
            pane.sendText((args["text"] ?? "") + (args["enter"] != nil ? "\r" : ""))
            return .success
        default:
            return .failure("unknown command \(request.cmd)")
        }
    }

    // Replies with the new layout, so the caller sees what it got.
    private func arrange(_ id: Int, _ request: Request) -> Response {
        guard let (tab, target) = anyPane(id: id) else { return .failure("no pane \(id)") }
        let args = request.args
        var notes: [String] = []
        switch request.cmd {
        case "resize":
            var wanted: [(axis: Axis, percent: Int)] = []
            for (key, axis) in [("width", Axis.horizontal), ("height", .vertical)] {
                guard let value = args[key] else { continue }
                guard let percent = Int(value), (1...99).contains(percent) else { return .failure("\(key) must be 1% to 99%") }
                wanted.append((axis, percent))
            }
            func name(_ axis: Axis) -> String { axis == .horizontal ? "width" : "height" }
            if let full = tab.fullAxis(of: target, among: wanted.map(\.axis)) {
                return .failure("pane %\(id) already spans the full \(name(full)); nothing changed")
            }
            guard let got = tab.resize(target, to: wanted) else { return .failure("cannot resize pane %\(id)") }
            notes = zip(wanted, got).filter { abs($0.percent - $1) > 1 }.map { wanted, got in
                "note: %\(id) \(name(wanted.axis)) is \(got)%, not \(wanted.percent)%: limited by minimum pane sizes"
            }
        case "move":
            guard let direction = Direction(name: args["direction"] ?? "") else {
                return .failure("direction must be left, right, up or down")
            }
            guard let other = args["to"].flatMap({ Int($0) }), other != id,
                  let beside = tab.allPanes.first(where: { PaneContainerView.id(of: $0) == other }) else {
                return .failure("--to needs another pane of the same tab")
            }
            tab.move(target, direction, of: beside)
        case "grid":
            tab.apply(.grid)
        default:
            tab.evenOut()
        }
        return Response(ok: true, text: (notes + [tab.describe(caller: caller(args))]).joined(separator: "\n"))
    }

    // The pane the command ran in; `--pane` may name another.
    private func caller(_ args: [String: String]) -> NSView? {
        args["caller"].flatMap { Int($0) }.flatMap { anyPane(id: $0)?.pane }
    }

    // Where a new pane goes for a direction name or `auto`. With no room, `auto` takes `fallback` (default right)
    // and `crowded` asks for a regrid, so panes don't pile into one column.
    private func spot(
        _ name: String?, for pane: NSView, in tab: PaneContainerView, fallback: String? = nil
    ) -> (pane: NSView, direction: Direction, crowded: Bool)? {
        if name == "auto" {
            if let roomy = tab.roomiestSplit(for: pane) { return (roomy.pane, roomy.direction, false) }
            return (pane, fallback.flatMap(Direction.init(name:)) ?? .right, true)
        }
        return name.flatMap(Direction.init(name:)).map { (pane, $0, false) }
    }

    // Tabs with a pane inside the worktree, in any window.
    func openTabs(in worktree: Worktree, of worktrees: [Worktree]) -> [PaneContainerView] {
        Self.all.flatMap(\.tabs).filter { tab in tab.panes.contains { $0.pwd.flatMap { owner(of: $0, in: worktrees) } == worktree } }
    }

    private func describe(_ worktrees: [Worktree]) -> String {
        worktrees.map { worktree in
            let open = openTabs(in: worktree, of: worktrees)
            var line = "\(worktree.path)  \(worktree.branch ?? "(detached)")  \(worktree.dirty ? "dirty" : "clean")"
            if !open.isEmpty { line += "  tab=" + open.map(name(of:)).joined(separator: ",") }
            if let status = open.compactMap(\.status).max(by: { $0.urgency < $1.urgency }) { line += "  status=\(status.rawValue)" }
            return line
        }.joined(separator: "\n")
    }

    // osascript: UNUserNotificationCenter needs an app bundle, which saltty doesn't have yet.
    private func notify(title: String, body: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = [
            "-e", "on run argv", "-e", "display notification (item 2 of argv) with title (item 1 of argv)", "-e", "end run",
            title, body,
        ]
        try? process.run()
    }
}

extension Direction {
    init?(name: String) {
        switch name {
        case "left": self = .left
        case "right": self = .right
        case "up": self = .up
        case "down": self = .down
        default: return nil
        }
    }
}
