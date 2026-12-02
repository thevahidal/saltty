import AppKit
import GhosttyKit

// One tab: a split tree of terminals and browser panes. Always has a terminal. Knows nothing about keys.
final class PaneContainerView: NSView {
    private static var nextID = 1
    let id: Int
    private let app: ghostty_app_t
    private var tree: SplitTree<NSView>
    private var overlays: [NSView] = []
    private let gap: CGFloat = 1
    private var lastFocused: NSView?
    private var lastTerminal: TerminalView?
    // Set by renaming; nil means "use the folder name".
    var customName: String?
    // Focus or a pane's cwd changed.
    var onChange: () -> Void = {}
    // The most urgent status among the panes.
    var status: PaneStatus? { panes.compactMap(\.status).max { $0.urgency < $1.urgency } }
    // The last pane closed.
    var onEmpty: () -> Void = {}
    var showNumbers = false {
        didSet { if showNumbers != oldValue { needsLayout = true } }
    }
    // While saltty waits for a key.
    var faded = false {
        didSet { if faded != oldValue { needsLayout = true } }
    }
    var copyMode: CopyModeView? {
        didSet {
            oldValue?.pane.perform("scroll_to_bottom")
            oldValue?.removeFromSuperview()
            if let copyMode { addSubview(copyMode) }
            needsLayout = true
        }
    }
    // One per pane while hint mode is up, in pane order.
    var hintViews: [HintView] = [] {
        didSet {
            oldValue.forEach { $0.removeFromSuperview() }
            hintViews.forEach { addSubview($0) }
            needsLayout = true
        }
    }

    // Set while the tab is pinned: the file name under ~/.config/saltty/tabs.
    var pinnedFile: String?

    init(app: ghostty_app_t, parent: ghostty_surface_t? = nil, spec: TabSpec? = nil) {
        self.app = app
        id = Self.nextID
        Self.nextID += 1
        if let spec {
            tree = SplitTree(spec.layout) { leaf in
                if case .browser(let address) = leaf, let url = URL(string: address) { return BrowserView(url: url) }
                if case .pane(let cwd, let command) = leaf { return TerminalView(app: app, cwd: cwd, command: command) }
                return TerminalView(app: app)
            }
            customName = spec.name
        } else {
            tree = .leaf(TerminalView(app: app, parent: parent))
        }
        // A saved tab of browser panes alone would have no folder or shell.
        if !tree.panes.contains(where: { $0 is TerminalView }) {
            tree = tree.splitting(tree.panes[0], .left, with: TerminalView(app: app))
        }
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        wantsLayer = true
        layer?.backgroundColor = Theme.line.cgColor
        tree.panes.forEach(addSubview)
    }

    var spec: TabSpec {
        TabSpec(name: customName, layout: tree.spec { pane in
            if let browser = pane as? BrowserView, let url = browser.url { return .browser(url: url.absoluteString) }
            let terminal = pane as? TerminalView
            return .pane(cwd: terminal?.pwd, command: terminal?.command)
        })
    }

    // Terminals only; `allPanes` has browser panes too.
    var panes: [TerminalView] { tree.panes.compactMap { $0 as? TerminalView } }

    var allPanes: [NSView] { tree.panes }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    var paneCount: Int { tree.panes.count }

    // Only a terminal of this tab; another tab's focus doesn't count.
    var focused: TerminalView? { focusedPane as? TerminalView }

    // A terminal or browser pane of this tab.
    var focusedPane: NSView? {
        guard let view = window?.firstResponder as? NSView else { return nil }
        return tree.panes.first { view.isDescendant(of: $0) }
    }

    // The terminal that names this tab and gives its folder.
    var mainPane: TerminalView { lastTerminal ?? panes[0] }

    func restoreFocus() {
        focus(lastFocused ?? mainPane)
    }

    func focus(_ pane: NSView) {
        window?.makeFirstResponder((pane as? BrowserView)?.webView ?? pane)
    }

    override func layout() {
        super.layout()
        for (pane, frame) in tree.frames(in: bounds, gap: gap) {
            pane.frame = frame
        }
        copyMode?.frame = copyMode?.pane.frame ?? .zero
        for view in hintViews { view.frame = view.pane.frame }
        updateOverlays()
        onChange()
    }

    private func updateOverlays() {
        overlays.forEach { $0.removeFromSuperview() }
        overlays = []
        let focused = focusedPane
        if let focused { lastFocused = focused }
        if let terminal = focused as? TerminalView { lastTerminal = terminal }
        let alpha: CGFloat = faded ? 0.35 : 1
        for (i, pane) in tree.panes.enumerated() {
            pane.alphaValue = alpha
            if pane === focused {
                let line = PassThroughView(frame: NSRect(x: pane.frame.minX, y: pane.frame.minY, width: pane.frame.width, height: 1))
                line.wantsLayer = true
                line.layer?.backgroundColor = Theme.accent.cgColor
                line.alphaValue = alpha
                add(line, above: pane)
            }
            let terminal = pane as? TerminalView
            let name = terminal.map { $0.title ?? $0.processName ?? "" } ?? (pane as? BrowserView)?.label ?? ""
            let label = nameLabel(
                (["\(i + 1) · \(name)"] + [terminal?.status?.rawValue].compactMap { $0 }).joined(separator: " · "),
                in: pane.frame)
            label.alphaValue = alpha
            add(label, above: pane)
            if showNumbers, i < 9 {
                add(numberBadge(i + 1, at: pane.frame.origin), above: pane)
            }
        }
    }

    private func add(_ overlay: NSView, above pane: NSView) {
        addSubview(overlay, positioned: .above, relativeTo: pane)
        overlays.append(overlay)
    }

    private func nameLabel(_ text: String, in frame: NSRect) -> NSView {
        let label = NSTextField(labelWithString: text)
        label.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        label.textColor = Theme.faint
        label.sizeToFit()
        let size = label.frame.size
        let view = PassThroughView(frame: NSRect(x: frame.maxX - 10 - size.width, y: frame.minY + 6, width: size.width, height: size.height))
        view.addSubview(label)
        return view
    }

    private func numberBadge(_ n: Int, at origin: CGPoint) -> NSView {
        let size: CGFloat = 36
        let label = NSTextField(labelWithString: "\(n)")
        label.font = .monospacedSystemFont(ofSize: 20, weight: .bold)
        label.textColor = Theme.window
        label.alignment = .center
        label.sizeToFit()
        label.frame = NSRect(x: 0, y: (size - label.frame.height) / 2, width: size, height: label.frame.height)
        let badge = PassThroughView(frame: NSRect(x: origin.x + 8, y: origin.y + 8, width: size, height: size))
        badge.wantsLayer = true
        badge.layer?.backgroundColor = Theme.accent.cgColor
        badge.layer?.cornerRadius = 8
        badge.addSubview(label)
        return badge
    }

    // MARK: Panes

    func split(_ direction: Direction) {
        if let target = focusedPane { split(target, direction) }
    }

    // Beside a browser pane, the new terminal starts in the tab's folder.
    @discardableResult
    func split(_ target: NSView, _ direction: Direction, cwd: String? = nil, command: String? = nil, focus: Bool = true) -> TerminalView? {
        let parent = (target as? TerminalView)?.surface
        let pane = TerminalView(app: app, parent: parent, cwd: cwd ?? (parent == nil ? mainPane.pwd : nil), command: command)
        insert(pane, beside: target, direction, focus: focus)
        return pane
    }

    // Reuses this tab's browser pane unless `split` asks for a new one; never takes focus.
    @discardableResult
    func openBrowser(_ url: URL, beside target: NSView, split: Direction? = nil) -> BrowserView {
        if split == nil, let browser = tree.panes.lazy.compactMap({ $0 as? BrowserView }).first {
            browser.load(url)
            return browser
        }
        let browser = BrowserView(url: url)
        insert(browser, beside: target, split ?? .right, focus: false)
        return browser
    }

    static func id(of pane: NSView) -> Int? {
        (pane as? TerminalView)?.id ?? (pane as? BrowserView)?.id
    }

    // For `saltty panes`: one line per pane in `g`+number order, so an agent can pick where to put things.
    func describe(caller: NSView?) -> String {
        let focused = focusedPane
        let size = bounds.size
        let lines = tree.frames(in: bounds, gap: gap).map { pane, frame in
            func percent(_ value: CGFloat, _ total: CGFloat) -> String { "\(Int((value / max(total, 1) * 100).rounded()))%" }
            var parts = ["%\(Self.id(of: pane) ?? 0)"]
            if let terminal = pane as? TerminalView {
                parts += ["terminal", "\"\(terminal.title ?? terminal.processName ?? "")\""]
            } else if let browser = pane as? BrowserView {
                parts += ["browser", "\"\(browser.label)\""]
            }
            parts += [
                "x=\(percent(frame.minX, size.width))", "y=\(percent(frame.minY, size.height))",
                "w=\(percent(frame.width, size.width))", "h=\(percent(frame.height, size.height))",
            ]
            if let terminal = pane as? TerminalView {
                if let pwd = terminal.pwd { parts.append("cwd=\(pwd)") }
                if let status = terminal.status { parts.append("status=\(status.rawValue)") }
            }
            if let url = (pane as? BrowserView)?.url { parts.append("url=\(url.absoluteString)") }
            if pane === focused { parts.append("focused") }
            if pane === caller { parts.append("you") }
            return parts.joined(separator: " ")
        }
        return (["tab @\(id) \"\(customName ?? mainPane.pwd.map { ($0 as NSString).lastPathComponent } ?? "~")\""] + lines).joined(separator: "\n")
    }

    private func insert(_ pane: NSView, beside target: NSView, _ direction: Direction, focus: Bool) {
        tree = tree.splitting(target, direction, with: pane)
        addSubview(pane)
        needsLayout = true
        layoutSubtreeIfNeeded()
        if focus { self.focus(pane) }
        onChange()
    }

    func focus(_ direction: Direction, atEdge edge: PaneEdge) {
        guard let from = focusedPane else { return }
        if let to = tree.neighbor(of: from, direction, in: bounds, gap: gap) {
            focus(to)
            return
        }
        switch edge {
        case .stop: break
        case .wrap:
            if let to = tree.wrapped(from: from, direction, in: bounds, gap: gap) { focus(to) }
        case .split: split(direction)
        }
    }

    // Numbers follow the tree: left before right, top before bottom.
    func focus(number: Int) {
        let panes = tree.panes
        guard (1...panes.count).contains(number) else { return }
        focus(panes[number - 1])
    }

    // A terminal asks Ghostty first, which confirms if a process is running; a browser pane just closes.
    func closeFocused() {
        if let surface = focused?.surface {
            ghostty_surface_request_close(surface)
        } else if let browser = focusedPane {
            close(browser, confirm: false)
        }
    }

    func close(_ pane: NSView, confirm: Bool) {
        guard tree.panes.contains(where: { $0 === pane }) else { return }
        if confirm {
            let alert = NSAlert()
            alert.messageText = "Close pane?"
            alert.informativeText = "A process is still running in this pane."
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        let wasFocused = focusedPane === pane
        if copyMode?.pane === pane { copyMode = nil }
        hintViews = []
        pane.removeFromSuperview()
        (pane as? TerminalView)?.close()
        if lastFocused === pane { lastFocused = nil }
        if lastTerminal === pane { lastTerminal = nil }
        // The last terminal takes the tab with it, browser panes and all.
        guard let rest = tree.removing(pane), rest.panes.contains(where: { $0 is TerminalView }) else {
            onEmpty()
            return
        }
        tree = rest
        needsLayout = true
        if wasFocused { restoreFocus() }
    }
}

// Lets clicks through to the pane underneath.
private final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
