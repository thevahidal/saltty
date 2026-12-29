import AppKit
import GhosttyKit

// The window's content: top bar, the current tab, status bar. Also routes saltty's keys.
final class WindowView: NSView {
    let app: ghostty_app_t
    let settings = Settings.load()
    let bar = TopBar()
    private let status = StatusBar()
    private let whichKey = WhichKeyView()
    // Every tab stays in the view tree; only the current one is visible.
    private(set) var tabs: [PaneContainerView] = []
    private var current = 0
    private static weak var jumpedFrom: TerminalView?
    private var leader = LeaderController()
    // Keys saltty ate, so their keyUp and auto-repeats don't reach the terminal.
    private var swallowed: Set<UInt16> = []
    // The wait state the which-key panel was last scheduled or shown for.
    private var whichKeyFor = LeaderController.Waiting.none
    private var hintMode: HintMode?
    private var picker: WorktreePicker?
    private var rewind: RewindView?
    private weak var rewindReturn: NSView?
    var mission: MissionControl?
    var palette: PalettePanel?
    var held: HeldHint?
    var peek: PeekView?
    private var quitHint: NSView?
    // The tab last pressed in the bar: the one a drag carries, even if the current one changes under it.
    private weak var pressed: PaneContainerView?
    // The tab shown before this one, and whether a torn-off tab is making way for it.
    private weak var previous: PaneContainerView?
    private var peeking = false
    weak var draggedHeader: PaneHeaderView?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []

    var panes: PaneContainerView { tabs[current] }

    init(app: ghostty_app_t) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        addSubview(bar)
        addSubview(status)
        whichKey.isHidden = true
        addSubview(whichKey)
        bar.onSelect = { [weak self] index in
            self?.show(index)
            self?.pressed = self?.panes
        }
        bar.onRename = { [weak self] index in self?.rename(index) }
        // After the click finishes, as this can put up a dialog and removes the tab clicked.
        bar.onClose = { [weak self] index in
            guard let tab = self?.tabs[index] else { return }
            DispatchQueue.main.async { tab.closeAll() }
        }
        bar.onNew = { [weak self] in self?.run(.newTab) }
        bar.onMove = { [weak self] index in
            guard let self, let from = tabs.firstIndex(where: { $0 === self.pressed }) else { return }
            moveTab(from, to: index)
        }
        bar.onTear = { [weak self] point in self?.hover(at: point) }
        bar.onSettle = { [weak self] in
            Self.clearHover()
            self?.unpeek()
        }
        bar.onDrop = { [weak self] point in self?.drop(at: point) }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            // Not `self?.handle(event) ?? event`: that turns a swallowed nil back into the event.
            guard let self else { return event }
            guard let event = self.handle(event) else { return nil }
            guard let guest = MirrorGuest.shared, event.window === self.window, [.keyDown, .keyUp, .flagsChanged].contains(event.type) else { return event }
            guest.deliver(event)
            return nil
        }
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    // ⌘Tab hides its Tab key from us, so the switch looks like a ⌘ tap.
    private func resetLeader() {
        leader.reset()
        refreshWaiting()
        // Its key up goes to another window.
        _ = letGo()
        // Only the key window's terminal shows a focused cursor.
        if let window, let surface = (window.firstResponder as? TerminalView)?.surface {
            ghostty_surface_set_focus(surface, window.isKeyWindow)
        }
    }

    override var isFlipped: Bool { true }

    // In full screen the toolbar turns opaque and covers our bar, so hide it there.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        for name in [NSWindow.didResignKeyNotification, NSWindow.didBecomeKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resetLeader() }
            })
        }
        let changes = [(NSWindow.willEnterFullScreenNotification, false), (NSWindow.didExitFullScreenNotification, true)]
        for (name, visible) in changes {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.window?.toolbar?.isVisible = visible
                    self?.needsLayout = true
                }
            })
        }
    }

    // Before the window goes: nothing may call back into it, and its shells end.
    func shutDown() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        endWorktrees()
        mission?.stop()
        Self.clearHover()
        for tab in tabs.reversed() { Self.closed.push(.tab(tab.spec, pinnedFile: tab.pinnedFile)) }
        for tab in tabs {
            tab.onChange = {}
            tab.onClosed = { _ in }
            tab.panes.forEach { $0.close() }
            tab.allPanes.forEach { ($0 as? MirrorPane)?.stop() }
            tab.removeFromSuperview()
        }
        tabs = []
    }

    override func layout() {
        super.layout()
        // Match the title bar height, so the window buttons sit centered in our bar.
        // Full screen has no title bar or buttons.
        let fullScreen = window?.styleMask.contains(.fullScreen) ?? false
        let barHeight = fullScreen ? 36 : window.map { $0.frame.height - $0.contentLayoutRect.height } ?? 36
        bar.leftInset = fullScreen ? 14 : (window?.standardWindowButton(.zoomButton)?.frame.maxX ?? 64) + 14
        bar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        let statusHeight: CGFloat = 24
        status.frame = NSRect(x: 0, y: bounds.height - statusHeight, width: bounds.width, height: statusHeight)
        let area = NSRect(x: 0, y: barHeight, width: bounds.width, height: bounds.height - barHeight - statusHeight)
        for tab in tabs {
            tab.frame = area
        }
        let width = min(880, area.width - 32)
        let height = whichKey.preferredHeight
        whichKey.frame = NSRect(x: area.midX - width / 2, y: area.maxY - 16 - height, width: width, height: height)
        rewind?.frame = area
        mission?.frame = area
        peek?.frame = area.insetBy(dx: area.width * 0.12, dy: area.height * 0.08)
        if let palette {
            let width = min(620, area.width - 32)
            palette.frame = NSRect(x: area.midX - width / 2, y: area.minY + area.height * 0.16, width: width, height: palette.preferredHeight)
        }
        if let picker {
            let height = picker.preferredHeight
            picker.frame = NSRect(x: area.midX - width / 2, y: area.maxY - 16 - height, width: width, height: height)
        }
    }

    // First ⌘Q shows a hint; a second one while it is up quits.
    func requestQuit() {
        if quitHint != nil { NSApp.terminate(nil); return }
        let label = NSTextField.mono("Press ⌘Q again to quit", size: 13, color: Theme.text, weight: .medium)
        let hint = NSView(frame: NSRect(x: 0, y: 0, width: label.frame.width + 40, height: label.frame.height + 24))
        hint.wantsLayer = true
        hint.layer?.backgroundColor = Theme.panel.cgColor
        hint.layer?.borderColor = Theme.raisedBorder.cgColor
        hint.layer?.borderWidth = 1
        hint.layer?.cornerRadius = 12
        label.setFrameOrigin(NSPoint(x: 20, y: 12))
        hint.addSubview(label)
        hint.setFrameOrigin(NSPoint(x: bounds.midX - hint.frame.width / 2, y: bounds.midY - hint.frame.height / 2))
        addSubview(hint)
        quitHint = hint
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.quitHint?.removeFromSuperview()
            self?.quitHint = nil
        }
    }

    // MARK: Tabs

    func addTab(parent: ghostty_surface_t? = nil, spec: TabSpec? = nil, pinnedFile: String? = nil, nextToCurrent: Bool = false, replay: Snapshot? = nil, fork: Bool = false) {
        let tab = PaneContainerView(app: app, parent: parent, spec: spec, replay: replay, fork: fork)
        tab.pinnedFile = pinnedFile
        insert(tab, at: nextToCurrent ? current + 1 : tabs.count)
    }

    func insert(_ tab: PaneContainerView, at index: Int) {
        tab.onChange = { [weak self] in self?.refreshBar() }
        tab.onEmpty = { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.remove(tab)
        }
        tab.onClosed = { Self.closed.push($0) }
        tab.onPaneDrag = { [weak self, weak tab] header, drag in
            guard let self, let tab else { return }
            self.dragPane(header, in: tab, drag)
        }
        addSubview(tab, positioned: .below, relativeTo: mission ?? bar)
        tabs.insert(tab, at: index)
        show(index, under: true)
    }

    private static var closed = ClosedStack()

    private func reopenClosed() {
        switch Self.closed.pop() {
        case .tab(let spec, let pinnedFile):
            let tab = PaneContainerView(app: app, spec: spec)
            tab.pinnedFile = pinnedFile
            insert(tab, at: insertionIndex(current + 1, pinned: pinnedFile != nil, among: tabs.map { $0.pinnedFile != nil }))
        case .pane(let leaf): panes.reopen(leaf)
        case .browserTab(let url, let id, let profile):
            // Its own pane if that's still open, else one of this tab's, else a new one.
            let browsers = { (tabs: [PaneContainerView]) in tabs.flatMap(\.allPanes).compactMap { $0 as? BrowserPane } }
            let home = browsers(Self.all.flatMap(\.tabs)).first { $0.id == id } ?? browsers([panes]).first { $0.profile == profile }
            guard let home, let tab = home.superview as? PaneContainerView else {
                panes.focus(panes.openBrowser(url, beside: panes.focusedPane ?? panes.mainPane, profile: profile))
                break
            }
            _ = Self.reveal(tab)
            home.open(url)
            tab.focus(home)
        case nil: break
        }
    }

    // `under` what's being typed in the palette or mission control, so the rest of it doesn't go to a terminal.
    func show(_ index: Int, under: Bool = false) {
        guard tabs.indices.contains(index) else { return }
        let typing = under && (palette != nil || mission != nil)
        if hintMode != nil { endHints() }
        endWorktrees()
        endRewind()
        if !typing {
            endPalette()
            endMission()
        }
        if tabs.indices.contains(current), current != index { previous = tabs[current] }
        current = index
        for (i, tab) in tabs.enumerated() {
            tab.isHidden = i != index
            if i != index {
                tab.showNumbers = false
                tab.faded = false
            }
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        if !typing { panes.restoreFocus() }
        refreshBar()
    }

    // Brings the tab's window forward with the tab showing.
    @discardableResult
    static func reveal(_ tab: PaneContainerView) -> WindowView? {
        for view in all {
            guard let index = view.tabs.firstIndex(where: { $0 === tab }) else { continue }
            view.bringForward()
            view.show(index)
            return view
        }
        return nil
    }

    private func focus(_ pane: TerminalView) {
        guard let tab = pane.superview as? PaneContainerView, let view = Self.reveal(tab) else { return }
        view.window?.makeFirstResponder(pane)
    }

    func remove(_ tab: PaneContainerView) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        let wasCurrent = index == current
        endRewind()
        Self.all.forEach { $0.mission?.drop(tab) }
        tabs.remove(at: index)
        if index < current || current == tabs.count { current = max(current - 1, 0) }
        // Last: this cancels a drag from the tab, which can switch tabs.
        tab.removeFromSuperview()
        if tabs.isEmpty {
            endMission()
            endPalette()
            Self.lastTabClosed(in: self)
        } else if wasCurrent {
            show(min(index, tabs.count - 1), under: true)
        } else {
            refreshBar()
        }
    }

    // Moves a tab, as far as its pinned or unpinned group goes.
    func moveTab(_ from: Int, to index: Int) {
        let target = clampedMove(of: from, to: index, pinned: tabs.map { $0.pinnedFile != nil })
        if target != from { reorder(from, to: target) }
    }

    private func reorder(_ from: Int, to: Int) {
        let shown = panes
        tabs.insert(tabs.remove(at: from), at: to)
        current = tabs.firstIndex { $0 === shown } ?? current
        TabStore.saveOrder(Self.all.flatMap(\.tabs).compactMap(\.pinnedFile))
        refreshBar()
    }

    // The tab keeps its shells; only its window changes. This window closes if it was the last one.
    func move(_ tab: PaneContainerView, to other: WindowView, at index: Int = .max) {
        guard other !== self, tabs.contains(where: { $0 === tab }) else { return }
        tab.copyMode = nil
        tab.hintViews = []
        tab.showNumbers = false
        tab.faded = false
        remove(tab)
        let pinned = other.tabs.map { $0.pinnedFile != nil }
        other.insert(tab, at: insertionIndex(index, pinned: tab.pinnedFile != nil, among: pinned))
        other.present()
        TabStore.saveOrder(Self.all.flatMap(\.tabs).compactMap(\.pinnedFile))
    }

    func moveToNewWindow(_ tab: PaneContainerView, at point: NSPoint? = nil) {
        // It may have closed since the move was asked for.
        guard tabs.contains(where: { $0 === tab }) else { return }
        // Puts the pointer about where it held the tab.
        let corner = point.map { NSPoint(x: $0.x - 120, y: $0.y + 18) }
        // Alone in its window, so the window itself moves.
        guard tabs.count > 1 else {
            if let corner, window?.styleMask.contains(.fullScreen) == false { window?.setFrameTopLeftPoint(corner) }
            return
        }
        let other = Self.open(app: app, beside: window)
        if let corner { other.window?.setFrameTopLeftPoint(corner) }
        move(tab, to: other)
    }

    // Where a tab dragged off its bar can go; nil is a window of its own.
    private enum TabTarget {
        case bar(WindowView, Int)
        case panes(PaneContainerView, PaneContainerView.DropTarget)
        // Over a window but on nothing, such as a divider.
        case stay
    }

    private func tabTarget(for tab: PaneContainerView, at point: NSPoint) -> TabTarget? {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: DragPreview.windowNumber)
        guard let view = Self.all.first(where: { $0.window?.windowNumber == number }), let window = view.window else { return nil }
        if let index = view.bar.index(at: point) { return view === self ? nil : .bar(view, index) }
        // A pinned tab would come back from its file, so it stays a tab.
        guard tab.pinnedFile == nil, view.panes !== tab else { return nil }
        let drop = view.panes.dropTarget(for: tab.allPanes[0], at: window.convertPoint(fromScreen: point))
        return drop.map { .panes(view.panes, $0) } ?? .stay
    }

    // While the dragged tab is off its bar: a preview follows the pointer, and shows where it would go.
    private func hover(at point: NSPoint) {
        guard let tab = pressed, let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        // Makes way, so it can be dropped into the panes of the tab before.
        if panes === tab, tabs.count > 1 {
            let other = previous.flatMap { previous in tabs.firstIndex { $0 === previous } } ?? (index > 0 ? index - 1 : 1)
            show(other)
            peeking = true
        }
        let target = tabTarget(for: tab, at: point)
        var action = "New window"
        if case .stay = target { action = "No change" }
        for view in Self.all {
            var place: Int?
            if case .bar(let other, let at) = target, other === view {
                place = insertionIndex(at, pinned: tab.pinnedFile != nil, among: view.tabs.map { $0.pinnedFile != nil })
                action = "Move to this window"
            }
            view.bar.openGap(at: place, width: bar.width(ofTab: index))
            for shown in view.tabs {
                if case .panes(let other, let drop) = target, other === shown {
                    shown.makeRoom(for: tab, on: drop)
                    shown.highlight(shown.landing(of: tab, on: drop))
                    action = drop.zone.label(wholeTab: drop.pane == nil)
                } else {
                    shown.putBack()
                    shown.highlight(nil)
                }
            }
        }
        DragPreview.show(name(of: tab), of: tab, action: action, at: point) {
            (bar.screenFrame(ofTab: index) ?? CGRect(origin: point, size: .zero), tab.bounds.size, zip(tab.allPanes, tab.outline).map { DragPreview.Tile($0, at: $1) })
        }
    }

    private static func clearHover() {
        DragPreview.hide()
        for view in all {
            view.bar.openGap(at: nil, width: 0)
            view.tabs.forEach {
                $0.putBack(animated: false)
                $0.highlight(nil)
            }
        }
    }

    // Back to the dragged tab: it returned to the bar, or the drag ended.
    private func unpeek() {
        guard peeking else { return }
        peeking = false
        if let index = tabs.firstIndex(where: { $0 === pressed }) { show(index) }
    }

    // The dragged tab let go away from its bar.
    private func drop(at point: NSPoint) {
        guard let tab = pressed, tabs.contains(where: { $0 === tab }) else { return }
        let target = tabTarget(for: tab, at: point)
        let card = DragPreview.cardFrame, panes = tab.allPanes
        // After the mouse event finishes: this can close the window.
        DispatchQueue.main.async { [weak self, weak tab] in
            guard let self, let tab, tabs.contains(where: { $0 === tab }) else { return }
            switch target {
            case .bar(let view, let index): move(tab, to: view, at: index)
            case .panes(let other, let drop):
                merge(tab, into: other, on: drop)
                other.land(panes, from: card)
            case .stay: break
            case nil:
                moveToNewWindow(tab, at: point)
                tab.land(panes, from: card)
            }
        }
    }

    private func rename(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        let tab = tabs[index]
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = name(of: tab)
        let alert = NSAlert()
        alert.messageText = "Rename tab \(index + 1)"
        alert.informativeText = "Leave it empty to use the folder name."
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            let name = field.stringValue.trimmingCharacters(in: .whitespaces)
            tab.customName = name.isEmpty ? nil : name
        }
        // The last tab may have closed while the alert was up.
        guard !tabs.isEmpty else { return }
        panes.restoreFocus()
        refreshBar()
    }

    // MARK: Session and pinned tabs

    // Pinned tabs are left out: they reopen from their own files.
    var spec: WindowSpec {
        let plain = tabs.filter { $0.pinnedFile == nil }
        return WindowSpec(
            tabs: plain.map(\.spec),
            current: tabs.isEmpty ? 0 : plain.firstIndex { $0 === tabs[current] } ?? 0,
            frame: window?.frameDescriptor
        )
    }

    private func togglePin(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        let tab = tabs[index]
        if let file = tab.pinnedFile {
            TabStore.unpin(file: file)
            tab.pinnedFile = nil
        } else {
            // Keeps an existing command; otherwise the running program, unless it's a shell.
            for pane in tab.panes where pane.command == nil {
                pane.command = pane.processName.flatMap { TerminalView.shells.contains($0) ? nil : $0 }
            }
            let file = name(of: tab).replacingOccurrences(of: "/", with: "-")
            TabStore.pin(tab.spec, file: file)
            tab.pinnedFile = file
        }
        // Either way it lands on the boundary: last pinned, or first unpinned.
        reorder(index, to: tabs.filter { $0 !== tab && $0.pinnedFile != nil }.count)
    }

    func name(of tab: PaneContainerView) -> String {
        tab.customName
            ?? tab.mainPane.pwd.map { ($0 as NSString).lastPathComponent }
            ?? "~"
    }

    func refreshBar() {
        guard !tabs.isEmpty else { return }
        Self.scheduleSave()
        bar.show(
            tabs: tabs.map { ($0.id, name(of: $0), $0.pinnedFile != nil, $0.status) },
            current: current,
            branch: (panes.focused ?? panes.mainPane).pwd.flatMap(gitBranch)
        )
        refreshStatus()
    }

    private func refreshStatus() {
        let number = Self.all.count > 1 ? Self.all.firstIndex { $0 === self }.map { $0 + 1 } : nil
        status.show(mode: mode, tab: name(of: panes), panes: panes.paneCount, window: number, detail: detail)
    }

    // MARK: Keys

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === window else { return event }
        if let mirror = panes.focusedPane as? MirrorPane, [.keyDown, .keyUp, .flagsChanged].contains(event.type) {
            return mirrorKey(event, mirror)
        }
        let mods = event.modifierFlags.intersection([.shift, .control, .option, .command])
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            leader.otherInput()
            if let palette, !palette.frame.contains(convert(event.locationInWindow, from: nil)) { endPalette() }
        case .flagsChanged:
            leader.modifiersChanged(cmdOnly: mods == .command, cmd: mods.contains(.command), at: event.timestamp)
            refreshWaiting()
        case .keyUp:
            if let hint = letGo(event.keyCode) { open(hint.target, from: hint.pane) }
            return swallowed.remove(event.keyCode) == nil ? event : nil
        case .keyDown:
            // esc puts a dragged tab or pane back.
            if event.keyCode == 53, bar.cancelDrag() || draggedHeader?.cancelDrag() == true {
                swallowed.insert(event.keyCode)
                return nil
            }
            // Auto-repeats of the key held for a peek.
            if held != nil, event.isARepeat { return nil }
            if let picker, leader.waiting == .none, !mods.contains(.command) {
                worktreeKey(picker, event.shortcutCharacters(event.characters))
                refreshWaiting()
                swallowed.insert(event.keyCode)
                return nil
            }
            if let palette, mods == .command, let offset = ["j": 1, "k": -1][event.shortcutCharacters(event.charactersIgnoringModifiers)] {
                palette.step(offset)
                leader.otherInput()
                swallowed.insert(event.keyCode)
                return nil
            }
            // An answer being typed goes to its field.
            if let mission, !mission.isTyping, leader.waiting == .none, !mods.contains(.command) {
                switch mission.key(event.shortcutCharacters(event.characters)) {
                case .stay: break
                case .close: leaveMission(to: panes)
                case .open(let tab): leaveMission(to: tab)
                }
                refreshWaiting()
                swallowed.insert(event.keyCode)
                return nil
            }
            // So do hints.
            // A click on a minimized pane took them down.
            if hintMode != nil, panes.hintViews.isEmpty { endHints() }
            if hintMode != nil, leader.waiting == .none, !mods.contains(.command) {
                hintKey(event.shortcutCharacters(event.characters), code: event.keyCode)
                refreshWaiting()
                swallowed.insert(event.keyCode)
                return nil
            }
            // So does rewind.
            if let view = rewind, leader.waiting == .none, !mods.contains(.command) {
                switch view.key(event.shortcutCharacters(event.characters)) {
                case .stay: break
                case .exit: endRewind()
                case .branch(let snapshot):
                    endRewind()
                    var spec = snapshot.tab
                    spec.key = nil
                    spec.name = (spec.name ?? "tab") + " (branch)"
                    addTab(spec: spec, nextToCurrent: true, replay: snapshot, fork: true)
                }
                refreshWaiting()
                swallowed.insert(event.keyCode)
                return nil
            }
            // Copy mode takes every key but saltty's own.
            if let copy = panes.copyMode, leader.waiting == .none, !mods.contains(.command) {
                // A search can be in any language.
                let key = copy.isSearching ? event.characters ?? "" : event.shortcutCharacters(event.characters)
                if !copy.key(key) { panes.copyMode = nil }
                refreshWaiting()
                swallowed.insert(event.keyCode)
                return nil
            }
            if event.isARepeat, swallowed.contains(event.keyCode) { return nil }
            if mods == [.command, .shift], event.shortcutCharacters(event.charactersIgnoringModifiers).lowercased() == "w" {
                panes.closeAll()
                swallowed.insert(event.keyCode)
                return nil
            }
            let shift = mods.contains(.shift)
            var key = event.shortcutCharacters(event.charactersIgnoringModifiers)
            // Move mode reads number keys by position (AZERTY needs ⇧ for digits), and ⇧h as h.
            if leader.waiting == .move {
                if let digit = Self.digitKeys[event.keyCode] { key = digit }
                else if shift { key = event.characters(byApplyingModifiers: .command) ?? key }
            }
            leader.hasBrowser = panes.allPanes.contains { $0 is BrowserPane }
            leader.inBrowser = panes.focusedPane is BrowserPane
            leader.browserNewTab = settings.browserNewTab
            let result = leader.key(key, cmdOnly: mods == .command, cmdShift: mods == [.command, .shift], shift: shift)
            if case .perform(let action) = result {
                run(action)
                // Moving starts, and the panel covers the maximized pane's pictures.
                if leader.waiting == .move { hideWhichKey() }
            }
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

    // Every key goes to the mirrored saltty but ⌘esc, which leaves it, and ⌘⇧esc, which closes it. Once stopped, ⌘w does too.
    private func mirrorKey(_ event: NSEvent, _ mirror: MirrorPane) -> NSEvent? {
        leader.reset()
        refreshWaiting()
        if event.type == .keyUp, swallowed.remove(event.keyCode) != nil { return nil }
        let mods = event.modifierFlags.intersection([.shift, .control, .option, .command])
        let closes = event.keyCode == 53 && mods == [.command, .shift]
            || mirror.stopped && mods == .command && event.shortcutCharacters(event.charactersIgnoringModifiers) == "w"
        if event.type == .keyDown, closes {
            swallowed.insert(event.keyCode)
            // ⌘ is still down, and letting go of it isn't a tap.
            leader.modifiersChanged(cmdOnly: true, cmd: true, at: event.timestamp)
            leader.otherInput()
            panes.closeFocused()
        } else if event.type == .keyDown, event.keyCode == 53, mods.contains(.command) {
            swallowed.insert(event.keyCode)
            panes.focus(panes.mainPane)
        } else {
            mirror.key(event)
        }
        return nil
    }

    private static let digitKeys: [UInt16: String] = [18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9"]

    func run(_ action: LeaderAction) {
        // A key can close or move what's being dragged, or put up a dialog.
        _ = bar.cancelDrag()
        draggedHeader?.cancelDrag()
        // Any saltty key leaves copy mode and hints first.
        panes.copyMode = nil
        if hintMode != nil { endHints() }
        endWorktrees()
        endRewind()
        endPalette()
        if action != .mission { endMission() }
        switch action {
        case .resize, .movePaneToWindow, .layout, .undoLayout, .redoLayout: panes.restoreMaximized()
        default: break
        }
        switch action {
        case .focus(let direction):
            if let pane = panes.focused, pane.takesNavKeys { pane.sendNavKey(direction) }
            else if !settings.browserTabsAsPanes || (panes.focusedPane as? BrowserPane)?.step(direction) != true { panes.focus(direction, atEdge: settings.paneEdge) }
        case .split(let direction): panes.split(direction)
        case .resize(let direction, let big): panes.resize(direction, big: big)
        case .movePane(let direction): panes.movePane(direction)
        // A tab's only pane takes the tab with it, so no empty shell is left behind.
        case .movePaneToWindow(let number) where panes.allPanes.count == 1: run(.moveTabToWindow(number))
        case .movePaneToWindow(let number):
            DispatchQueue.main.async { [weak self] in self?.moveFocusedPane(toWindow: number) }
        case .moveTab(let offset): moveTab(current, to: current + offset)
        case .moveTabToWindow(let number):
            let tab = panes
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard let number else { return self.moveToNewWindow(tab) }
                let all = Self.all
                if all.indices.contains(number - 1) { self.move(tab, to: all[number - 1]) }
            }
        case .goToPane(let number): panes.focus(number: number)
        case .layout(let layout): panes.apply(layout)
        case .maximize: panes.toggleMaximized()
        case .undoLayout: panes.undoLayout()
        case .redoLayout: panes.redoLayout()
        case .reopenClosed: reopenClosed()
        case .close: panes.closeFocused()
        case .newTab: addTab(parent: (panes.focused ?? panes.mainPane).surface, nextToCurrent: true)
        case .newWindow:
            let view = Self.open(app: app, beside: window)
            view.addTab(parent: (panes.focused ?? panes.mainPane).surface)
            view.present()
        case .goToTab(let number): show(number - 1)
        case .nextWaiting:
            let all = Self.all.flatMap(\.tabs).flatMap(\.panes)
            let from = panes.focused ?? panes.mainPane
            let start = all.firstIndex { $0 === from } ?? -1
            guard let next = nextWaiting(in: all.map(\.status), after: start) else { break }
            Self.jumpedFrom = from
            focus(all[next])
        case .jumpBack:
            guard let back = Self.jumpedFrom else { break }
            Self.jumpedFrom = panes.focused
            focus(back)
        case .renameTab:
            // After the key event finishes, so the modal alert doesn't run inside the monitor.
            let index = current
            DispatchQueue.main.async { [weak self] in self?.rename(index) }
        case .copyMode: panes.copyMode = panes.focused.flatMap(CopyModeView.init)
        case .hints: if (panes.focusedPane as? BrowserPane)?.page.startHints() != true { startHints() }
        case .worktrees: startWorktrees()
        case .review: startReview()
        case .mission: if mission == nil { startMission() } else { leaveMission(to: panes) }
        case .palette: startPalette()
        case .task: startTask()
        case .rewind: startRewind()
        case .browser(let command):
            let browser = panes.focusedPane as? BrowserPane ?? panes.allPanes.lazy.compactMap { $0 as? BrowserPane }.first
            browser?.run(command)
        case .pinTab:
            let index = current
            DispatchQueue.main.async { [weak self] in self?.togglePin(index) }
        }
    }

    private var mode: String? {
        switch leader.waiting {
        case .none: mission != nil ? "ALL TABS" : rewind != nil ? "REWIND" : picker != nil ? "TREE" : hintMode != nil ? "HINT" : panes.copyMode == nil ? nil : "COPY"
        case .leader: "LEADER"
        case .split: "SPLIT"
        case .resize: "RESIZE"
        case .move: "MOVE"
        case .go: "GO"
        case .layout: "LAYOUT"
        case .browser: "BROWSER"
        case .paint: "PAINT"
        }
    }

    // Replaces the tab info in the status bar.
    private var detail: String? {
        if let rewind { return rewind.status }
        guard let hintMode else { return panes.copyMode?.status }
        let count = hintMode.count
        guard count > 0 else { return "no targets" }
        let inPanes = hintMode.panes.filter { !$0.isEmpty }.count
        return "\(count) \(count == 1 ? "target" : "targets") in \(inPanes) \(inPanes == 1 ? "pane" : "panes")"
    }

    // MARK: Rewind

    private func startRewind() {
        Recorder.record([panes], reason: "rewind")
        guard let view = RewindView(snapshots: Recorder.snapshots(of: panes)) else { return }
        view.onStep = { [weak self] in self?.refreshStatus() }
        addSubview(view, positioned: .below, relativeTo: bar)
        rewind = view
        rewindReturn = panes.focusedPane
        window?.makeFirstResponder(view)
        needsLayout = true
    }

    private func endRewind() {
        guard let view = rewind else { return }
        view.removeFromSuperview()
        rewind = nil
        window?.makeFirstResponder(rewindReturn ?? panes.mainPane)
        rewindReturn = nil
    }

    // MARK: Worktrees

    private func startReview() {
        let pane = panes.focused ?? panes.mainPane
        guard let url = pane.pwd.flatMap(Review.url(for:)) else { return NSSound.beep() }
        let hasBrowser = panes.allPanes.contains { $0 is BrowserPane }
        panes.focus(panes.openReview(url, beside: pane, split: hasBrowser ? nil : .right))
    }

    private func startWorktrees() {
        guard let dir = (panes.focused ?? panes.mainPane).pwd else { return }
        let view = WorktreePicker()
        addSubview(view)
        picker = view
        needsLayout = true
        reloadWorktrees(in: dir)
    }

    private func endWorktrees() {
        picker?.removeFromSuperview()
        picker = nil
    }

    // Git runs off the main thread; the list can be slow with many worktrees.
    private func reloadWorktrees(in dir: String) {
        DispatchQueue.global().async { [weak self] in
            let list = listWorktrees(in: dir)
            DispatchQueue.main.async {
                guard let self, let picker = self.picker else { return }
                guard let list else { return self.endWorktrees() }
                picker.show(list.map { WorktreeRow(worktree: $0, tabs: self.openTabs(in: $0, of: list)) })
                self.needsLayout = true
            }
        }
    }

    private func worktreeKey(_ picker: WorktreePicker, _ key: String) {
        switch picker.key(key) {
        case .stay: break
        case .close: endWorktrees()
        case .open(let row):
            endWorktrees()
            if let tab = row.tabs.first {
                Self.reveal(tab)
            } else {
                addTab(spec: TabSpec(name: nil, layout: .pane(cwd: row.worktree.path, command: nil)))
            }
        case .remove(let row): removeWorktree(row, picker: picker)
        case .merge(let row): mergeWorktree(row, picker: picker)
        }
    }

    private func mergeWorktree(_ row: WorktreeRow, picker: WorktreePicker) {
        guard let main = picker.rows.first(where: \.worktree.isMain)?.worktree else { return }
        if row.worktree.isMain { return picker.message = "pick the worktree to merge" }
        ask("Merge \(row.worktree.branch ?? "(detached)") into \(main.branch ?? "(detached)")?", in: main.path, button: "Merge", picker: picker) {
            Saltty.mergeWorktree(row.worktree, into: main) ?? "merged"
        }
    }

    private func removeWorktree(_ row: WorktreeRow, picker: WorktreePicker) {
        guard let main = picker.rows.first(where: \.worktree.isMain)?.worktree else { return }
        if row.worktree.isMain { return picker.message = "the main worktree stays" }
        if !row.tabs.isEmpty { return picker.message = "close its tab first" }
        let note = row.worktree.dirty ? "\nIt has uncommitted changes, so git will refuse." : ""
        ask("Remove worktree \(row.worktree.branch ?? "(detached)")?", in: main.path, note: row.worktree.path + note, button: "Remove", picker: picker) {
            Saltty.removeWorktree(row.worktree, from: main)
        }
    }

    // `work` runs off the main thread and returns a message for the list.
    private func ask(_ question: String, in repo: String, note: String = "", button: String, picker: WorktreePicker, work: @escaping @Sendable () -> String?) {
        // After the key event finishes, so the modal alert doesn't run inside the monitor.
        DispatchQueue.main.async { [weak self, weak picker] in
            let alert = NSAlert()
            alert.messageText = question
            alert.informativeText = note
            alert.addButton(withTitle: button)
            alert.addButton(withTitle: "Cancel")
            let confirmed = alert.runModal() == .alertFirstButtonReturn
            if self?.tabs.isEmpty == false { self?.panes.restoreFocus() }
            guard confirmed else { return }
            DispatchQueue.global().async {
                let message = work()
                DispatchQueue.main.async {
                    guard let self, let picker, self.picker === picker else { return }
                    picker.message = message
                    self.reloadWorktrees(in: repo)
                }
            }
        }
    }

    // MARK: Hints

    private func startHints() {
        let views = panes.panes.filter(panes.isShown).map(HintView.init)
        let mode = HintMode(targets: views.map(\.targets))
        for (view, labeled) in zip(views, mode.panes) { view.labeled = labeled }
        panes.hintViews = views
        hintMode = mode
    }

    private func endHints() {
        hintMode = nil
        for tab in tabs { tab.hintViews = [] }
    }

    private func hintKey(_ key: String, code: UInt16) {
        // A pane closing takes the hints with it.
        guard var mode = hintMode, !panes.hintViews.isEmpty else { return endHints() }
        let result = mode.key(key)
        hintMode = mode
        switch result {
        case .stay: panes.hintViews.forEach { $0.typed = mode.typed }
        case .exit: endHints()
        case .pick(let index, let target, let copy):
            let pane = panes.hintViews[index].pane
            endHints()
            if copy || target.kind == .hash {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(target.text, forType: .string)
            } else {
                hold(target, from: pane, key: code)
            }
        }
    }

    private func open(_ target: Target, from pane: TerminalView) {
        guard pane.superview === panes else { return }
        if target.kind == .url, let url = URL(string: target.text) {
            show(url, from: pane)
        } else if case .path(let line) = target.kind {
            open(target.text, line: line, from: pane)
        }
    }

    // In the tab's browser pane, as a new browser tab; in the default app if it's off or there's no room.
    private func show(_ url: URL, from pane: TerminalView) {
        let reuse = panes.allPanes.contains { $0 is BrowserPane }
        let spot = reuse ? nil : panes.roomiestSplit(for: pane)
        guard settings.openInPane, reuse || spot != nil else {
            NSWorkspace.shared.open(url)
            return
        }
        let profile = panes.allPanes.lazy.compactMap { $0 as? BrowserPane }.first?.profile ?? settings.browserProfile
        panes.openBrowser(url, beside: spot?.pane ?? pane, split: spot?.direction, profile: profile)
    }

    // A file the editor opens goes in a split beside the pane it was found in.
    private func open(_ text: String, line: Int?, from pane: TerminalView) {
        var isFolder: ObjCBool = false
        guard let path = Hints.resolve(text, in: pane.pwd),
              FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return }
        // What a link points at decides, and is what opens.
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        switch Hints.opener(for: url.path, line: line, isFolder: isFolder.boolValue) {
        case .finder, .app: NSWorkspace.shared.open(url)
        case .reveal: NSWorkspace.shared.activateFileViewerSelecting([url])
        case .pane: show(url, from: pane)
        case .editor: panes.split(pane, .right, cwd: pane.pwd, command: Hints.editCommand(path: path, line: line))
        }
    }

    private func refreshWaiting() {
        guard !tabs.isEmpty else { return }
        let waiting = leader.waiting
        panes.showNumbers = waiting == .go
        refreshStatus()
        guard waiting != whichKeyFor else { return }
        whichKeyFor = waiting
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(showWhichKey), object: nil)
        if waiting == .none {
            hideWhichKey()
        } else if whichKey.isHidden {
            // Only after a pause, so the panel and fade never flash for someone typing fast.
            perform(#selector(showWhichKey), with: nil, afterDelay: 0.15)
        } else {
            showWhichKey()
        }
    }

    private func hideWhichKey() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(showWhichKey), object: nil)
        whichKey.isHidden = true
        panes.faded = false
    }

    @objc private func showWhichKey() {
        let (key, title) = switch leader.waiting {
        case .none, .leader: ("⌘", "leader")
        case .split: ("⌘ s", "split")
        case .resize: ("⌘ r", "resize")
        case .move: ("⌘ m", "move")
        case .go: ("⌘ g", "go to pane")
        case .layout: ("⌘ e", "layout")
        case .browser: ("⌘ b", "browser")
        case .paint: ("⌘ b p", "paint")
        }
        let hasBrowser = panes.allPanes.contains { $0 is BrowserPane }
        whichKey.show(key: key, title: title, hints: LeaderController.hints(for: leader.waiting, inBrowser: panes.focusedPane is BrowserPane).filter { hasBrowser || $0.action != "+browser" })
        whichKey.isHidden = false
        panes.faded = true
        needsLayout = true
    }
}

// Tabs on the left, the focused pane's git branch on the right.
final class TopBar: NSView {
    private var tabs: [TabView] = []
    private struct Drag {
        let tab: TabView
        // Where the tab was before, and where on it the pointer holds it.
        let from: Int
        let grab: CGFloat
        let start: CGPoint
        var x: CGFloat
        var last: NSPoint?
        var moved = false
        var torn = false
    }
    private var drag: Drag?
    private var tracking: Timer?
    // Room held open for a tab from another window.
    private var gap: (index: Int, width: CGFloat)?
    // Tabs glide to their places only while a drag is rearranging them.
    private var gliding = false
    // How far the tabs are scrolled, when even the narrowest don't fit.
    private var scroll: CGFloat = 0
    private var current: Int?
    // The current tab has to be brought into view.
    private var reveals = true
    // Its width and the room for tabs, last time.
    private var fitted = CGSize.zero
    // Where a dragged pane would land.
    // Into a tab, or a new one before the tab at an index.
    enum Spot: Equatable { case tab(Int), newTab(Int) }
    private var spot: Spot?
    private let spotMark = NSView()
    // Fills along a tab that is about to open.
    private let fuse = CALayer()
    private let add = NSButton()
    private let branchIcon = NSImageView()
    private let branch = NSTextField.mono("")
    private let line = NSView()
    var leftInset: CGFloat = 78 { didSet { needsLayout = true } }
    var onSelect: (Int) -> Void = { _ in }
    var onRename: (Int) -> Void = { _ in }
    var onClose: (Int) -> Void = { _ in }
    var onNew: () -> Void = {}
    // Where the pressed tab was dragged to.
    var onMove: (Int) -> Void = { _ in }
    // The pressed tab is being dragged away from the bar, at this point on screen.
    var onTear: (NSPoint) -> Void = { _ in }
    // It is back, or the drag ended.
    var onSettle: () -> Void = {}
    // It was let go away from the bar, at this point on screen.
    var onDrop: (NSPoint) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.window.cgColor

        branchIcon.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "git branch")?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
        branchIcon.contentTintColor = Theme.muted
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New tab")
        add.isBordered = false
        add.imagePosition = .imageOnly
        add.contentTintColor = Theme.muted
        add.toolTip = "New tab (⌘t)"
        add.target = self
        add.action = #selector(newTab)
        addSubview(add)
        spotMark.wantsLayer = true
        spotMark.layer?.borderColor = Theme.accent.cgColor
        spotMark.layer?.borderWidth = 1
        spotMark.layer?.cornerRadius = 8
        spotMark.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.14).cgColor
        fuse.backgroundColor = Theme.accent.cgColor
        fuse.anchorPoint = .zero
        fuse.transform = CATransform3DMakeScale(0, 1, 1)
        spotMark.layer?.addSublayer(fuse)
        spotMark.isHidden = true
        // Above the tabs, which are added later.
        spotMark.layer?.zPosition = 2
        addSubview(spotMark)
        branch.lineBreakMode = .byTruncatingTail
        addSubview(branchIcon)
        addSubview(branch)

        line.wantsLayer = true
        line.layer?.backgroundColor = Theme.line.cgColor
        line.isHidden = Theme.look == .floating
        addSubview(line)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    @objc private func newTab() { onNew() }

    // The window isn't movable, so this bar does the title bar's drag and double-click.
    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2 else {
            window?.performDrag(with: event)
            return
        }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": window?.performMiniaturize(nil)
        case "None": break
        default: window?.performZoom(nil)
        }
    }

    // Each tab keeps its view as it moves, so it can glide and a drag can stay on it.
    func show(tabs items: [(id: Int, name: String, pinned: Bool, status: PaneStatus?)], current: Int, branch: String?) {
        let old = tabs
        tabs = items.map { item in old.first { $0.id == item.id } ?? makeTab(item.id) }
        for tab in old where !tabs.contains(tab) { tab.removeFromSuperview() }
        for (i, tab) in tabs.enumerated() {
            tab.set(number: i + 1, name: items[i].name, pinned: items[i].pinned, status: items[i].status, current: i == current)
        }
        // A gap marked before a tab came or went may be past the end.
        if tabs.count != old.count { (spot, gap) = (nil, nil) }
        if tabs.count != old.count || current != self.current { reveals = true }
        self.current = current
        // The dragged tab closed under the pointer.
        if let drag, !tabs.contains(drag.tab) { endDrag() }
        self.branch.stringValue = branch ?? ""
        self.branch.isHidden = branch == nil
        branchIcon.isHidden = branch == nil
        needsLayout = true
    }

    private func makeTab(_ id: Int) -> TabView {
        let tab = TabView(id: id)
        let index = { [weak self, unowned tab] in self?.tabs.firstIndex(of: tab) }
        tab.onClick = { [weak self] in index().map { self?.onSelect($0) } }
        tab.onDoubleClick = { [weak self] in index().map { self?.onRename($0) } }
        tab.onClose = { [weak self] in index().map { self?.onClose($0) } }
        tab.onPress = { [weak self, unowned tab] event in self?.press(tab, event) }
        addSubview(tab)
        return tab
    }

    private func press(_ tab: TabView, _ event: NSEvent) {
        // Pressed again before the last release was seen.
        if drag != nil { endDrag() }
        guard let from = tabs.firstIndex(of: tab) else { return }
        let point = convert(event.locationInWindow, from: nil)
        drag = Drag(tab: tab, from: from, grab: point.x - tab.frame.minX, start: point, x: point.x)
        tracking = pollPointer { [weak self] in self?.track($0, down: $1) }
    }

    // Where the pointer is on screen, and whether the button is still held.
    func track(_ point: NSPoint, down: Bool) {
        if down { dragged(to: point) } else { release(at: point) }
    }

    private func dragged(to screen: NSPoint) {
        guard var drag, let window, screen != drag.last else { return }
        drag.last = screen
        self.drag = drag
        let point = convert(window.convertPoint(fromScreen: screen), from: nil)
        // A click that wobbles isn't a drag.
        guard drag.moved || hypot(point.x - drag.start.x, point.y - drag.start.y) > 4 else { return }
        drag.moved = true
        drag.x = point.x
        // Some slack, so a sloppy reorder doesn't tear the tab off.
        drag.torn = !bounds.insetBy(dx: 0, dy: -30).contains(point)
        drag.tab.lifted = true
        self.drag = drag
        if drag.torn {
            onTear(screen)
        } else {
            onSettle()
            // Counting the other tabs' midpoints keeps tabs of different widths from swapping back and forth.
            onMove(midpoints.enumerated().filter { tabs[$0.offset] !== drag.tab && $0.element < point.x }.count)
        }
        glide()
    }

    private func release(at point: NSPoint) {
        guard let drag else { return }
        if drag.torn { onDrop(point) }
        endDrag()
    }

    // Puts the dragged tab back where it was. False when there is no drag to cancel.
    func cancelDrag() -> Bool {
        guard let drag, drag.moved else { return false }
        onMove(drag.from)
        endDrag()
        return true
    }

    private func endDrag() {
        tracking?.invalidate()
        tracking = nil
        drag?.tab.lifted = false
        drag = nil
        onSettle()
        glide()
    }

    // What a pane dropped at this screen point goes into: a tab by its middle, else a new one between tabs.
    func spot(at point: NSPoint) -> Spot? {
        guard let window else { return nil }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        guard bounds.contains(local) else { return nil }
        // Where the tabs rest, so an opening gap can't change the answer under the pointer.
        let frames = restFrames(gap: nil), inView = self.inView(frames)
        guard let i = inView.first(where: { local.x <= frames[$0].maxX }) else { return .newTab(inView.upperBound) }
        let edge = frames[i].width * 0.2
        if local.x < frames[i].minX + edge { return .newTab(i) }
        return local.x > frames[i].maxX - edge ? .newTab(i + 1) : .tab(i)
    }

    // `width` is of the gap for a new tab; `opens` is how long until the drag resting on a tab opens it.
    func mark(_ new: Spot?, width: CGFloat = 40, opens: Double? = nil) {
        guard new != spot else { return }
        spot = new
        fuse.removeAllAnimations()
        if case .tab = new, let opens {
            let burn = CABasicAnimation(keyPath: "transform.scale.x")
            (burn.fromValue, burn.toValue) = (0, 1)
            burn.duration = opens
            fuse.add(burn, forKey: "burn")
        }
        if case .newTab(let index) = new { openGap(at: index, width: width) } else { openGap(at: nil, width: 0) }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func openGap(at index: Int?, width: CGFloat) {
        let new = index.map { (index: $0, width: width) }
        guard new?.index != gap?.index else { return }
        gap = new
        glide()
    }

    func screenFrame(ofTab index: Int) -> CGRect? {
        guard let window, tabs.indices.contains(index) else { return nil }
        return window.convertToScreen(convert(tabs[index].frame, to: nil))
    }

    // A tab that has just taken something in.
    func bounce(tab index: Int) {
        guard tabs.indices.contains(index) else { return }
        let tab = tabs[index]
        tab.spring(from: tab.frame.insetBy(dx: -6, dy: -4))
    }

    func width(ofTab index: Int) -> CGFloat { tabs[index].fittingSize.width }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { reveals = true }
        super.setFrameSize(newSize)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        // A wheel counts lines.
        scroll -= event.hasPreciseScrollingDeltas ? delta : delta * 24
        needsLayout = true
    }

    // Where tabs may be: up to the + and some of the branch.
    private var tabsEdge: CGFloat {
        let branchRoom = branch.isHidden ? 0 : min(branch.fittingSize.width, 120) + 36
        return max(leftInset + TabView.minWidth, bounds.width - 32 - branchRoom)
    }

    // As wide as they like while they fit; then the widest give way first, but not the current one.
    private var widths: [CGFloat] {
        let wanted = tabs.map(\.fittingSize.width)
        var room = tabsEdge - leftInset - 2 * CGFloat(tabs.count - 1)
        guard wanted.reduce(0, +) > room else { return wanted }
        let kept = current.flatMap { wanted.indices.contains($0) ? min(wanted[$0], room) : nil } ?? 0
        room -= kept
        let others = wanted.enumerated().filter { $0.offset != current }.map(\.element).sorted()
        var cap = TabView.minWidth
        for (i, width) in others.enumerated() {
            cap = room / CGFloat(others.count - i)
            if width > cap { break }
            room -= width
        }
        return wanted.enumerated().map { $0.offset == current ? kept : min($0.element, max(cap, TabView.minWidth)) }
    }

    private func glide() {
        gliding = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        gliding = false
    }

    // Where a tab dropped at this screen point would go, or nil off the bar.
    func index(at point: NSPoint) -> Int? {
        guard let window else { return nil }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        guard bounds.contains(local) else { return nil }
        let frames = restFrames(gap: nil), inView = self.inView(frames)
        return inView.lowerBound + frames[inView].filter { $0.midX < local.x }.count
    }

    // The tabs that aren't scrolled away.
    private func inView(_ frames: [NSRect]) -> Range<Int> {
        let first = frames.firstIndex { $0.minX >= leftInset - 1 } ?? frames.count
        return first..<max(first, (frames.lastIndex { $0.maxX <= tabsEdge + 1 } ?? -1) + 1)
    }

    // Where each tab's middle rests, ignoring any gap or glide under way.
    private var midpoints: [CGFloat] { restFrames(gap: nil).map(\.midX) }

    private func restFrames(gap: (index: Int, width: CGFloat)?, without torn: TabView? = nil) -> [NSRect] {
        var x = leftInset - scroll
        return widths.enumerated().map { i, width in
            if let gap, gap.index == i { x += gap.width + 2 }
            // A torn-off tab leaves no hole.
            defer { if tabs[i] !== torn { x += width + 2 } }
            return NSRect(x: x, y: (bounds.height - TabView.height) / 2, width: width, height: TabView.height)
        }
    }

    override func layout() {
        super.layout()
        let height = bounds.height, edge = tabsEdge
        let torn = drag?.torn == true ? drag?.tab : nil
        var frames = restFrames(gap: gap, without: torn)
        let fits = CGSize(width: current.flatMap { frames.indices.contains($0) ? frames[$0].width : nil } ?? 0, height: edge)
        if fits != fitted { reveals = true }
        fitted = fits
        let old = scroll
        scroll = min(max(0, scroll), max(0, (frames.last?.maxX ?? 0) + scroll - edge))
        if reveals, let current, frames.indices.contains(current) {
            let frame = frames[current].offsetBy(dx: old - scroll, dy: 0)
            if frame.minX < leftInset { scroll -= leftInset - frame.minX } else { scroll += max(0, frame.maxX - edge) }
        }
        reveals = false
        if scroll != old { frames = restFrames(gap: gap, without: torn) }
        for (tab, rest) in zip(tabs, frames) {
            var frame = rest
            if let drag, drag.moved, tab === drag.tab {
                // Follows the pointer.
                frame.origin.x = min(max(drag.x - drag.grab, leftInset), bounds.width - frame.width)
            }
            // Cut in half it would run under the buttons, so a tab shows whole or not at all.
            tab.isHidden = tab === torn || frame.minX < leftInset - 1 || (rest.maxX > edge + 1 && tab !== drag?.tab)
            if tab === torn { continue }
            if gliding, tab !== drag?.tab || drag?.moved == false, !tab.frame.isEmpty, tab.frame != frame {
                let old = tab.shownFrame
                tab.frame = frame
                tab.spring(from: old, scaling: false)
            } else {
                tab.frame = frame
            }
        }
        var x = min(edge, zip(tabs, frames).filter { $0.0 !== torn }.last?.1.maxX ?? leftInset) + 2
        if let gap, gap.index >= tabs.count { x += gap.width + 2 }
        add.frame = NSRect(x: x + 2, y: (height - 26) / 2, width: 26, height: 26)
        spotMark.isHidden = spot == nil
        if case .tab(let i) = spot, tabs.indices.contains(i) { spotMark.frame = tabs[i].frame }
        if case .newTab(let i) = spot, let gap {
            let start = i > 0 ? restFrames(gap: gap)[i - 1].maxX + 2 : leftInset
            spotMark.frame = NSRect(x: start, y: (height - 26) / 2, width: gap.width, height: 26)
        }
        fuse.bounds = CGRect(x: 0, y: 0, width: max(0, spotMark.bounds.width - 14), height: 2)
        fuse.position = CGPoint(x: 7, y: 2)
        x = add.frame.maxX

        branch.sizeToFit()
        let branchWidth = max(0, min(branch.frame.width, bounds.width - x - 40))
        branch.frame = NSRect(
            x: bounds.width - 14 - branchWidth, y: (height - branch.frame.height) / 2,
            width: branchWidth, height: branch.frame.height
        )
        let icon = branchIcon.image?.size ?? .zero
        branchIcon.frame = NSRect(
            x: branch.frame.minX - 5 - icon.width, y: (height - icon.height) / 2,
            width: icon.width, height: icon.height
        )
        line.frame = NSRect(x: 0, y: height - 1, width: bounds.width, height: 1)
    }
}

// One tab: its number and name. Click switches, double-click renames, ✕ closes, drag reorders or moves it to a window.
final class TabView: NSView {
    private let number = NSTextField(labelWithString: "")
    private let name = NSTextField(labelWithString: "")
    private let pin = NSImageView()
    private let dot = NSView()
    private let close = NSButton()
    private var current = false
    private var hovered = false {
        didSet {
            restyle()
            needsLayout = true
        }
    }
    // Held by the pointer.
    var lifted = false {
        didSet {
            layer?.zPosition = lifted ? 1 : 0
            layer?.shadowOpacity = lifted ? 0.6 : 0
            layer?.shadowRadius = 10
            layer?.shadowOffset = CGSize(width: 0, height: isFlipped ? 6 : -6)
            restyle()
        }
    }
    // The id of the tab it stands for.
    let id: Int
    var onClick: () -> Void = {}
    var onDoubleClick: () -> Void = {}
    var onClose: () -> Void = {}
    var onPress: (NSEvent) -> Void = { _ in }

    init(id: Int) {
        self.id = id
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        name.font = .systemFont(ofSize: 12, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        addSubview(number)
        addSubview(name)
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "pinned")?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .regular))
        addSubview(pin)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        addSubview(dot)
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close tab")?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))
        close.isBordered = false
        close.imagePosition = .imageOnly
        close.contentTintColor = Theme.muted
        close.toolTip = "Close tab (⌘⇧w)"
        close.target = self
        close.action = #selector(closeTab)
        addSubview(close)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    // The labels would otherwise take the click.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === close && close.alphaValue > 0 ? close : self
    }

    @objc private func closeTab() { onClose() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    private func restyle() {
        close.alphaValue = current || hovered ? 1 : 0
        name.textColor = current || hovered ? Theme.text : Theme.muted
        layer?.backgroundColor = (current ? Theme.raised : hovered ? Theme.panel : .clear).cgColor
        let edge = Theme.look == .floating ? Theme.accent.withAlphaComponent(0.25) : Theme.raisedBorder
        layer?.borderColor = (lifted ? Theme.accent : current ? edge : .clear).cgColor
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { return onDoubleClick() }
        onClick()
        onPress(event)
    }

    func set(number n: Int, name text: String, pinned: Bool, status: PaneStatus?, current: Bool) {
        number.stringValue = "\(n)"
        name.stringValue = text
        pin.isHidden = !pinned
        dot.isHidden = status == nil
        dot.layer?.backgroundColor = status?.color.cgColor
        toolTip = text
        pin.contentTintColor = current ? Theme.accent : Theme.faint
        number.font = .monospacedSystemFont(ofSize: 11, weight: current ? .bold : .regular)
        number.textColor = current ? Theme.accent : Theme.faint
        self.current = current
        restyle()
        dot.layer?.pulse(status == .running)
        needsLayout = true
    }

    override var fittingSize: NSSize {
        number.sizeToFit()
        name.sizeToFit()
        return NSSize(width: 10 + number.frame.width + 8 + name.frame.width + dotWidth + pinWidth + Self.closeWidth + 6, height: Self.height)
    }

    override func layout() {
        super.layout()
        number.sizeToFit()
        name.sizeToFit()
        number.setFrameOrigin(NSPoint(x: 10, y: (bounds.height - number.frame.height) / 2))
        // A narrow tab shows ✕ only when it's of use.
        let room = bounds.width - number.frame.maxX - 14 - dotWidth - pinWidth - (close.alphaValue > 0 ? Self.closeWidth : 0)
        name.frame = NSRect(x: number.frame.maxX + 8, y: (bounds.height - name.frame.height) / 2,
                            width: max(0, min(name.frame.width, room)), height: name.frame.height)
        let icon = pin.image?.size ?? .zero
        dot.frame = NSRect(x: name.frame.maxX + 6, y: (bounds.height - 6) / 2, width: 6, height: 6)
        pin.frame = NSRect(x: name.frame.maxX + dotWidth + 6, y: (bounds.height - icon.height) / 2, width: icon.width, height: icon.height)
        close.frame = NSRect(x: bounds.width - 22, y: (bounds.height - 18) / 2, width: 18, height: 18)
    }

    static let height: CGFloat = 26
    static let minWidth: CGFloat = 64
    // Always there, so tabs don't change width under the pointer.
    private static let closeWidth: CGFloat = 20
    private var dotWidth: CGFloat { dot.isHidden ? 0 : 12 }

    // Room for the pin icon, only while pinned.
    private var pinWidth: CGFloat { pin.isHidden ? 0 : 6 + (pin.image?.size.width ?? 0) }
}

// The branch checked out at `dir`, or a short hash when detached. Reads `.git` directly, no `git` process.
func gitBranch(in dir: String) -> String? {
    var url = URL(filePath: dir)
    while true {
        var git = url.appending(path: ".git")
        // Worktrees and submodules have a `.git` file pointing at the real git dir.
        if let file = try? String(contentsOf: git, encoding: .utf8), file.hasPrefix("gitdir: ") {
            let path = file.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
            git = path.hasPrefix("/") ? URL(filePath: path) : url.appending(path: path)
        }
        if let head = try? String(contentsOf: git.appending(path: "HEAD"), encoding: .utf8) {
            let ref = head.trimmingCharacters(in: .whitespacesAndNewlines)
            return ref.hasPrefix("ref: refs/heads/") ? String(ref.dropFirst(16)) : String(ref.prefix(7))
        }
        if url.path == "/" { return nil }
        url.deleteLastPathComponent()
    }
}
