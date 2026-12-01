import AppKit
import GhosttyKit

// One workspace: a split tree of terminals. Knows nothing about keys.
final class PaneContainerView: NSView {
    private let app: ghostty_app_t
    private var tree: SplitTree<TerminalView>
    private var overlays: [NSView] = []
    private let gap: CGFloat = 1
    private(set) var lastFocused: TerminalView?
    // Set by renaming; nil means "use the folder name".
    var customName: String?
    // Focus or a pane's cwd changed.
    var onChange: () -> Void = {}
    // The last pane closed.
    var onEmpty: () -> Void = {}
    var showNumbers = false {
        didSet { if showNumbers != oldValue { needsLayout = true } }
    }

    init(app: ghostty_app_t, parent: ghostty_surface_t? = nil) {
        self.app = app
        let first = TerminalView(app: app, parent: parent)
        tree = .leaf(first)
        lastFocused = first
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        wantsLayer = true
        layer?.backgroundColor = NSColor.separatorColor.cgColor
        addSubview(first)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    var firstPane: TerminalView { tree.panes[0] }

    // Only a pane of this workspace; another workspace's focus doesn't count.
    var focused: TerminalView? {
        guard let pane = window?.firstResponder as? TerminalView, pane.superview === self else { return nil }
        return pane
    }

    // The pane to show this workspace's folder and to focus when switching back to it.
    var mainPane: TerminalView { lastFocused ?? firstPane }

    func restoreFocus() {
        window?.makeFirstResponder(mainPane)
    }

    override func layout() {
        super.layout()
        for (pane, frame) in tree.frames(in: bounds, gap: gap) {
            pane.frame = frame
        }
        updateOverlays()
        onChange()
    }

    private func updateOverlays() {
        overlays.forEach { $0.removeFromSuperview() }
        overlays = []
        let focused = focused
        if let focused { lastFocused = focused }
        for (i, pane) in tree.panes.enumerated() {
            if pane !== focused {
                let dim = PassThroughView(frame: pane.frame)
                dim.wantsLayer = true
                dim.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
                add(dim, above: pane)
            }
            if showNumbers, i < 9 {
                add(numberBadge(i + 1, at: pane.frame.origin), above: pane)
            }
        }
    }

    private func add(_ overlay: NSView, above pane: NSView) {
        addSubview(overlay, positioned: .above, relativeTo: pane)
        overlays.append(overlay)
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
        guard let target = focused, let parent = target.surface else { return }
        let pane = TerminalView(app: app, parent: parent)
        tree = tree.splitting(target, direction, with: pane)
        addSubview(pane)
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(pane)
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
