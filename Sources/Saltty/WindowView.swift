import AppKit
import GhosttyKit

// The window's content: the top bar, then the current workspace. Also routes saltty's keys.
final class WindowView: NSView {
    private let app: ghostty_app_t
    private let settings = Settings.load()
    private let bar = TopBar()
    // Every workspace stays in the view tree; only the current one is visible.
    private var workspaces: [PaneContainerView] = []
    private var current = 0
    private var leader = LeaderController()
    // Keys saltty ate, so their keyUp and auto-repeats don't reach the terminal.
    private var swallowed: Set<UInt16> = []
    private var holdNumbers = false

    var panes: PaneContainerView { workspaces[current] }

    init(app: ghostty_app_t) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        addSubview(bar)
        bar.onSelect = { [weak self] index in self?.show(index) }
        bar.onRename = { [weak self] index in self?.rename(index) }
        addWorkspace(parent: nil)
        // Lives as long as the app; the window is never torn down.
        NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            // Not `self?.handle(event) ?? event`: that turns a swallowed nil back into the event.
            guard let self else { return event }
            return self.handle(event)
        }
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        // Match the title bar height, so the window buttons sit centered in our bar.
        let barHeight = window.map { $0.frame.height - $0.contentLayoutRect.height } ?? 36
        bar.leftInset = (window?.standardWindowButton(.zoomButton)?.frame.maxX ?? 64) + 14
        bar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        for workspace in workspaces {
            workspace.frame = NSRect(x: 0, y: barHeight, width: bounds.width, height: bounds.height - barHeight)
        }
    }

    // MARK: Workspaces

    private func addWorkspace(parent: ghostty_surface_t?) {
        let workspace = PaneContainerView(app: app, parent: parent)
        workspace.onChange = { [weak self] in self?.refreshBar() }
        workspace.onEmpty = { [weak self, weak workspace] in
            guard let self, let workspace else { return }
            self.remove(workspace)
        }
        addSubview(workspace, positioned: .below, relativeTo: bar)
        workspaces.append(workspace)
        show(workspaces.count - 1)
    }

    private func show(_ index: Int) {
        guard workspaces.indices.contains(index) else { return }
        current = index
        for (i, workspace) in workspaces.enumerated() {
            workspace.isHidden = i != index
            if i != index { workspace.showNumbers = false }
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        panes.restoreFocus()
        refreshBar()
    }

    private func remove(_ workspace: PaneContainerView) {
        guard let index = workspaces.firstIndex(where: { $0 === workspace }) else { return }
        let wasCurrent = index == current
        workspace.removeFromSuperview()
        workspaces.remove(at: index)
        if workspaces.isEmpty {
            NSApp.terminate(nil)
        } else if wasCurrent {
            show(min(index, workspaces.count - 1))
        } else {
            if index < current { current -= 1 }
            refreshBar()
        }
    }

    private func rename(_ index: Int) {
        guard workspaces.indices.contains(index) else { return }
        let workspace = workspaces[index]
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = name(of: workspace)
        let alert = NSAlert()
        alert.messageText = "Rename workspace \(index + 1)"
        alert.informativeText = "Leave it empty to use the folder name."
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            let name = field.stringValue.trimmingCharacters(in: .whitespaces)
            workspace.customName = name.isEmpty ? nil : name
        }
        panes.restoreFocus()
        refreshBar()
    }

    private func name(of workspace: PaneContainerView) -> String {
        workspace.customName
            ?? workspace.mainPane.pwd.map { ($0 as NSString).lastPathComponent }
            ?? "~"
    }

    private func refreshBar() {
        guard !workspaces.isEmpty else { return }
        let dir = (panes.focused ?? panes.mainPane).pwd
        bar.show(
            tabs: workspaces.map { name(of: $0) },
            current: current,
            cwd: dir.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? ""
        )
    }

    // MARK: Keys

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === window else { return event }
        let mods = event.modifierFlags.intersection([.shift, .control, .option, .command])
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            leader.otherInput()
        case .flagsChanged:
            let wasHeld = leader.isCmdHeld
            leader.modifiersChanged(cmdOnly: mods == .command, cmd: mods.contains(.command), at: event.timestamp)
            if leader.isCmdHeld, !wasHeld {
                perform(#selector(showHoldNumbers), with: nil, afterDelay: 0.3)
            } else if !leader.isCmdHeld {
                NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(showHoldNumbers), object: nil)
                holdNumbers = false
            }
            refreshWaiting()
        case .keyUp:
            return swallowed.remove(event.keyCode) == nil ? event : nil
        case .keyDown:
            if event.isARepeat, swallowed.contains(event.keyCode) { return nil }
            let result = leader.key(event.charactersIgnoringModifiers ?? "", cmdOnly: mods == .command)
            if case .perform(let action) = result { run(action) }
            refreshWaiting()
            if case .pass = result {
                // macOS often skips keyUp for ⌘ chords, so drop any stale entry.
                swallowed.remove(event.keyCode)
                return event
            }
            swallowed.insert(event.keyCode)
            return nil
        default:
            break
        }
        return event
    }

    @objc private func showHoldNumbers() {
        holdNumbers = true
        refreshWaiting()
    }

    private func run(_ action: LeaderAction) {
        switch action {
        case .focus(let direction): panes.focus(direction, atEdge: settings.paneEdge)
        case .split(let direction): panes.split(direction)
        case .goToPane(let number): panes.focus(number: number)
        case .close: panes.closeFocused()
        case .newWorkspace: addWorkspace(parent: (panes.focused ?? panes.mainPane).surface)
        case .goToWorkspace(let number): show(number - 1)
        case .renameWorkspace:
            // After the key event finishes, so the modal alert doesn't run inside the monitor.
            let index = current
            DispatchQueue.main.async { [weak self] in self?.rename(index) }
        }
    }

    private func refreshWaiting() {
        panes.showNumbers = holdNumbers || leader.waiting == .go
        bar.waiting = switch leader.waiting {
        case .none: nil
        case .leader: "LEADER"
        case .split: "SPLIT  h j k l"
        case .go: "GO  1–9"
        }
    }
}

// Workspace tabs on the left, the focused pane's cwd on the right.
final class TopBar: NSView {
    private var tabs: [TabView] = []
    private let cwd = NSTextField(labelWithString: "")
    private let chip = NSView()
    private let chipLabel = NSTextField(labelWithString: "")
    private let line = NSView()
    var leftInset: CGFloat = 78 { didSet { needsLayout = true } }
    var onSelect: (Int) -> Void = { _ in }
    var onRename: (Int) -> Void = { _ in }
    // Shown as an amber chip while saltty waits for the next key.
    var waiting: String? {
        didSet {
            guard waiting != oldValue else { return }
            chipLabel.stringValue = waiting ?? ""
            chip.isHidden = waiting == nil
            needsLayout = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.window.cgColor

        cwd.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        cwd.textColor = Theme.muted
        cwd.lineBreakMode = .byTruncatingHead
        addSubview(cwd)

        chip.wantsLayer = true
        chip.layer?.backgroundColor = Theme.accent.cgColor
        chip.layer?.cornerRadius = 4
        chip.isHidden = true
        chipLabel.font = .monospacedSystemFont(ofSize: 11, weight: .bold)
        chipLabel.textColor = Theme.window
        chip.addSubview(chipLabel)
        addSubview(chip)

        line.wantsLayer = true
        line.layer?.backgroundColor = Theme.line.cgColor
        addSubview(line)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    func show(tabs names: [String], current: Int, cwd: String) {
        while tabs.count < names.count {
            let tab = TabView()
            let index = tabs.count
            tab.onClick = { [weak self] in self?.onSelect(index) }
            tab.onDoubleClick = { [weak self] in self?.onRename(index) }
            addSubview(tab)
            tabs.append(tab)
        }
        while tabs.count > names.count {
            tabs.removeLast().removeFromSuperview()
        }
        for (i, tab) in tabs.enumerated() {
            tab.set(number: i + 1, name: names[i], current: i == current)
        }
        self.cwd.stringValue = cwd
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        var x = leftInset
        for tab in tabs {
            let size = tab.fittingSize
            tab.frame = NSRect(x: x, y: (height - size.height) / 2, width: size.width, height: size.height)
            x = tab.frame.maxX + 2
        }

        chipLabel.sizeToFit()
        let chipSize = NSSize(width: chipLabel.frame.width + 14, height: 20)
        chip.frame = NSRect(x: x + 10, y: (height - chipSize.height) / 2, width: chipSize.width, height: chipSize.height)
        chipLabel.setFrameOrigin(NSPoint(x: 7, y: (chipSize.height - chipLabel.frame.height) / 2))

        cwd.sizeToFit()
        let cwdLeft = chip.isHidden ? x : chip.frame.maxX
        let cwdWidth = max(0, min(cwd.frame.width, bounds.width - cwdLeft - 28))
        cwd.frame = NSRect(
            x: bounds.width - 14 - cwdWidth, y: (height - cwd.frame.height) / 2,
            width: cwdWidth, height: cwd.frame.height
        )
        line.frame = NSRect(x: 0, y: height - 1, width: bounds.width, height: 1)
    }
}

// One workspace tab: its number and name. Click switches, double-click renames.
final class TabView: NSView {
    private let number = NSTextField(labelWithString: "")
    private let name = NSTextField(labelWithString: "")
    var onClick: () -> Void = {}
    var onDoubleClick: () -> Void = {}

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        name.font = .systemFont(ofSize: 12, weight: .medium)
        addSubview(number)
        addSubview(name)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    // Clicks here switch tabs instead of dragging the window.
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick() } else { onClick() }
    }

    func set(number n: Int, name text: String, current: Bool) {
        number.stringValue = "\(n)"
        name.stringValue = text
        number.font = .monospacedSystemFont(ofSize: 11, weight: current ? .bold : .regular)
        number.textColor = current ? Theme.accent : Theme.faint
        name.textColor = current ? Theme.text : Theme.muted
        layer?.backgroundColor = (current ? Theme.raised : .clear).cgColor
        layer?.borderColor = (current ? Theme.raisedBorder : .clear).cgColor
        needsLayout = true
    }

    override var fittingSize: NSSize {
        number.sizeToFit()
        name.sizeToFit()
        return NSSize(width: 10 + number.frame.width + 8 + name.frame.width + 10, height: 26)
    }

    override func layout() {
        super.layout()
        number.sizeToFit()
        name.sizeToFit()
        number.setFrameOrigin(NSPoint(x: 10, y: (bounds.height - number.frame.height) / 2))
        name.setFrameOrigin(NSPoint(x: number.frame.maxX + 8, y: (bounds.height - name.frame.height) / 2))
    }
}
