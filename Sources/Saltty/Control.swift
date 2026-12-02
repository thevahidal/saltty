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
        for tab in tabs {
            if let pane = tab.panes.first(where: { $0.id == id }) { return (tab, pane) }
        }
        return nil
    }

    func handleControl(_ request: Request) -> Response {
        if request.cmd == "ping" { return .success }
        guard let id = request.pane else { return .failure("no pane given") }
        guard let (tab, pane) = pane(id: id) else { return .failure("no pane \(id)") }
        let args = request.args
        switch request.cmd {
        case "set-status":
            let name = args["status"] ?? ""
            guard name == "clear" || PaneStatus(rawValue: name) != nil else {
                return .failure("status must be running, waiting, done or clear")
            }
            pane.status = PaneStatus(rawValue: name)
            return .success
        case "notify":
            let visible = NSApp.isActive && tab.focused === pane && !tab.isHidden
            if !visible { notify(title: args["title"] ?? "", body: args["body"] ?? "") }
            return .success
        case "split":
            guard let direction = Direction(name: args["direction"] ?? "") else {
                return .failure("direction must be left, right, up or down")
            }
            guard let new = tab.split(pane, direction, cwd: args["cwd"], command: args["command"], focus: args["focus"] != nil) else {
                return .failure("cannot split")
            }
            return Response(ok: true, pane: new.id)
        case "pane-info":
            return Response(ok: true, pane: pane.id, tab: tab.id)
        case "list-panes":
            let id = args["tab"].flatMap { Int($0) }
            guard let listed = id.map({ id in tabs.first { $0.id == id } }) ?? tab else { return .failure("no tab \(id ?? 0)") }
            return Response(ok: true, panes: listed.panes.map(\.id))
        case "set-title":
            pane.title = args["title"]
            return .success
        case "close":
            tab.close(pane, confirm: false)
            return .success
        case "browser":
            guard let url = args["url"].flatMap(URL.init(string:)) else { return .failure("not a URL") }
            tab.openBrowser(url, beside: pane)
            return .success
        case "send-keys":
            pane.sendText((args["text"] ?? "") + (args["enter"] != nil ? "\r" : ""))
            return .success
        default:
            return .failure("unknown command \(request.cmd)")
        }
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
