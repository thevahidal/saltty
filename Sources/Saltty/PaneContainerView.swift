import AppKit
import GhosttyKit

// One tab: a split tree of terminals. Knows nothing about keys.
final class PaneContainerView: NSView {
    private static var nextID = 1
    let id: Int
    private let app: ghostty_app_t
    private var tree: SplitTree<TerminalView>
    private var overlays: [NSView] = []
    private let gap: CGFloat = 1
    private(set) var lastFocused: TerminalView?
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
            tree = SplitTree(spec.layout) { TerminalView(app: app, cwd: $0, command: $1) }
            customName = spec.name
        } else {
            tree = .leaf(TerminalView(app: app, parent: parent))
        }
        lastFocused = tree.panes[0]
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        wantsLayer = true
        layer?.backgroundColor = Theme.line.cgColor
        tree.panes.forEach(addSubview)
    }

    var spec: TabSpec {
        TabSpec(name: customName, layout: tree.spec { .pane(cwd: $0.pwd, command: $0.command) })
    }

    var panes: [TerminalView] { tree.panes }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    var firstPane: TerminalView { tree.panes[0] }

    var paneCount: Int { tree.panes.count }

    // Only a pane of this tab; another tab's focus doesn't count.
    var focused: TerminalView? {
        guard let pane = window?.firstResponder as? TerminalView, pane.superview === self else { return nil }
        return pane
    }

    // The pane to show this tab's folder and to focus when switching back to it.
    var mainPane: TerminalView { lastFocused ?? firstPane }

    func restoreFocus() {
        window?.makeFirstResponder(mainPane)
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
        let focused = focused
        if let focused { lastFocused = focused }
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
            let label = nameLabel(
                (["\(i + 1) · \(pane.title ?? pane.processName ?? "")"] + [pane.status?.rawValue].compactMap { $0 }).joined(separator: " · "),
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
        if let target = focused { split(target, direction) }
    }

    @discardableResult
    func split(_ target: TerminalView, _ direction: Direction, cwd: String? = nil, command: String? = nil, focus: Bool = true) -> TerminalView? {
        guard let parent = target.surface else { return nil }
        let pane = TerminalView(app: app, parent: parent, cwd: cwd, command: command)
        tree = tree.splitting(target, direction, with: pane)
        addSubview(pane)
        needsLayout = true
        layoutSubtreeIfNeeded()
        if focus { window?.makeFirstResponder(pane) }
        return pane
    }

    func focus(_ direction: Direction, atEdge edge: PaneEdge) {
        guard let from = focused else { return }
        if let to = tree.neighbor(of: from, direction, in: bounds, gap: gap) {
            window?.makeFirstResponder(to)
            return
        }
        switch edge {
        case .stop: break
        case .wrap:
            if let to = tree.wrapped(from: from, direction, in: bounds, gap: gap) { window?.makeFirstResponder(to) }
        case .split: split(direction)
        }
    }

    // Numbers follow the tree: left before right, top before bottom.
    func focus(number: Int) {
        let panes = tree.panes
        guard (1...panes.count).contains(number) else { return }
        window?.makeFirstResponder(panes[number - 1])
    }

    func closeFocused() {
        if let surface = focused?.surface { ghostty_surface_request_close(surface) }
    }

    func close(_ pane: TerminalView, confirm: Bool) {
        guard tree.panes.contains(where: { $0 === pane }) else { return }
        if confirm {
            let alert = NSAlert()
            alert.messageText = "Close pane?"
            alert.informativeText = "A process is still running in this pane."
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        let wasFocused = focused === pane
        if copyMode?.pane === pane { copyMode = nil }
        hintViews = []
        pane.removeFromSuperview()
        pane.close()
        if lastFocused === pane { lastFocused = nil }
        guard let rest = tree.removing(pane) else {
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
