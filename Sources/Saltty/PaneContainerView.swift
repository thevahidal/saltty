import AppKit
import GhosttyKit

final class PaneContainerView: NSView {
    private let app: ghostty_app_t
    private var tree: SplitTree<TerminalView>
    private var leader = LeaderController()
    // Keys the leader ate, so their keyUp doesn't reach the terminal either.
    private var swallowedKeyCodes: Set<UInt16> = []
    private var dimViews: [NSView] = []
    private let gap: CGFloat = 1
    // Focus or a pane's cwd changed.
    var onChange: () -> Void = {}

    init(app: ghostty_app_t) {
        self.app = app
        let first = TerminalView(app: app)
        tree = .leaf(first)
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        wantsLayer = true
        layer?.backgroundColor = NSColor.separatorColor.cgColor
        addSubview(first)
        // Lives as long as the app; the container is never torn down.
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            // Not `self?.handleLeader(event) ?? event`: that turns a swallowed nil back into the event.
            guard let self else { return event }
            return self.handleLeader(event)
        }
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    var firstPane: TerminalView { tree.panes[0] }

    var focused: TerminalView? { window?.firstResponder as? TerminalView }

    override func layout() {
        super.layout()
        for (pane, frame) in tree.frames(in: bounds, gap: gap) {
            pane.frame = frame
        }
        updateDim()
        onChange()
    }

    private func updateDim() {
        dimViews.forEach { $0.removeFromSuperview() }
        let focused = focused
        dimViews = tree.panes.filter { $0 !== focused }.map { pane in
            let dim = DimView(frame: pane.frame)
            dim.wantsLayer = true
            dim.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
            addSubview(dim, positioned: .above, relativeTo: pane)
            return dim
        }
    }

    // MARK: Leader

    private func handleLeader(_ event: NSEvent) -> NSEvent? {
        guard event.window === window else { return event }

        if event.type == .keyUp {
            return swallowedKeyCodes.remove(event.keyCode) == nil ? event : nil
        }

        // Holding a leader key auto-repeats after the leader is done.
        if event.isARepeat, swallowedKeyCodes.contains(event.keyCode) { return nil }

        let flags = event.modifierFlags.intersection([.shift, .control, .option, .command])
        if leader.isPending {
            swallowedKeyCodes.insert(event.keyCode)
            if let action = leader.handle(event.charactersIgnoringModifiers ?? "") {
                perform(action)
            }
            return nil
        }
        if flags == .command, event.charactersIgnoringModifiers == ";" {
            swallowedKeyCodes.insert(event.keyCode)
            leader.start()
            return nil
        }
        // macOS often skips keyUp for ⌘ chords, so drop any stale entry.
        swallowedKeyCodes.remove(event.keyCode)
        return event
    }

    private func perform(_ action: LeaderAction) {
        switch action {
        case .splitRight: split(.horizontal)
        case .splitDown: split(.vertical)
        case .close:
            if let surface = focused?.surface { ghostty_surface_request_close(surface) }
        case .focus(let direction):
            guard let from = focused,
                  let to = tree.neighbor(of: from, direction, in: bounds, gap: gap) else { return }
            window?.makeFirstResponder(to)
        }
    }

    // MARK: Panes

    private func split(_ axis: Axis) {
        guard let target = focused, let parent = target.surface else { return }
        let pane = TerminalView(app: app, parent: parent)
        tree = tree.splitting(target, axis: axis, with: pane)
        addSubview(pane)
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(pane)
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
        guard let rest = tree.removing(pane) else {
            NSApp.terminate(nil)
            return
        }
        let wasFocused = focused === pane
        tree = rest
        pane.removeFromSuperview()
        pane.close()
        needsLayout = true
        if wasFocused || focused == nil { window?.makeFirstResponder(tree.panes[0]) }
    }
}

// Lets clicks through to the pane underneath.
private final class DimView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
