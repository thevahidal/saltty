import AppKit
import GhosttyKit

// Every window is a WindowView; they share one session file and one control socket.
final class SalttyWindow: NSWindow {
    // Shown in another saltty's pane, it is off screen but should look and act as if in front.
    private var isMirrored: Bool { MirrorGuest.shared?.window === self }
    override var isKeyWindow: Bool { isMirrored || super.isKeyWindow }
    override var isMainWindow: Bool { isMirrored || super.isMainWindow }
    override var occlusionState: NSWindow.OcclusionState { isMirrored ? .visible : super.occlusionState }
    private weak var pressed: NSView?

    // AppKit drops clicks on a window whose app isn't active.
    override func sendEvent(_ event: NSEvent) {
        guard isMirrored else { return super.sendEvent(event) }
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            guard let hit = contentView?.superview?.hitTest(event.locationInWindow) else { return }
            pressed = hit
            if event.type == .rightMouseDown { return hit.rightMouseDown(with: event) }
            if hit !== firstResponder, hit.acceptsFirstResponder { _ = makeFirstResponder(hit) }
            hit.mouseDown(with: event)
        case .leftMouseDragged: pressed?.mouseDragged(with: event)
        case .leftMouseUp: pressed?.mouseUp(with: event)
        case .rightMouseDragged: pressed?.rightMouseDragged(with: event)
        case .rightMouseUp: pressed?.rightMouseUp(with: event)
        default: super.sendEvent(event)
        }
    }

    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect {
        MirrorGuest.shared != nil ? frame : super.constrainFrameRect(frame, to: screen)
    }

    // Refused here: a view that says no in becomeFirstResponder has already cost the last one its focus.
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if (responder as? FocusWebView)?.mayTakeFocus == false { return false }
        return super.makeFirstResponder(responder)
    }
}

extension WindowView: NSWindowDelegate {
    private static var windows: [NSWindow] = []
    private static var saving = true
    private static var pendingSave: DispatchWorkItem?
    private static var pendingReason = "layout"

    static var all: [WindowView] { windows.compactMap { $0.contentView as? WindowView } }

    // The window has no tabs yet; add some, then `present`.
    static func open(app: ghostty_app_t, frame: String? = nil, beside other: NSWindow? = nil) -> WindowView {
        let window = SalttyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "saltty"
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        // Otherwise the title bar drags the window from under a dragged tab. TopBar moves it.
        window.isMovable = false
        // Our own bar draws under a transparent title bar; the compact toolbar makes it tall enough.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbar = NSToolbar(identifier: "saltty")
        window.toolbarStyle = .unifiedCompact
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.window
        let view = WindowView(app: app)
        window.contentView = view
        window.delegate = view
        if let frame {
            window.setFrame(from: frame)
        } else if let other, !other.styleMask.contains(.fullScreen) {
            window.setFrame(other.frame.offsetBy(dx: 24, dy: -24), display: false)
        } else {
            window.center()
        }
        windows.append(window)
        return view
    }

    func present() {
        bringForward()
        panes.restoreFocus()
        // Window numbers show only with more than one.
        Self.all.forEach { $0.refreshBar() }
    }

    func bringForward() {
        guard let window else { return }
        if let guest = MirrorGuest.shared { guest.show(window) } else { window.makeKeyAndOrderFront(nil) }
    }

    // The last session's windows; pinned tabs go first in the first one.
    static func restore(app: ghostty_app_t) {
        let pinned = TabStore.loadPinned()
        let saved = Settings.load().restore ? TabStore.loadSession()?.windows ?? [] : []
        let specs = saved.isEmpty ? [WindowSpec(tabs: [], current: 0)] : saved
        for (i, spec) in specs.enumerated() {
            let pins = i == 0 ? pinned : []
            // A window that only held pinned tabs, which are all in the first one now.
            if pins.isEmpty, spec.tabs.isEmpty, specs.count > 1 { continue }
            let view = open(app: app, frame: spec.frame)
            for (file, saved) in pins {
                var tab = saved
                tab.key = tab.key ?? "pin-\(file)"
                view.addTab(spec: tab, pinnedFile: file, replay: tab.key.flatMap { TabStore.loadLog($0).items.last })
            }
            for tab in spec.tabs { view.addTab(spec: tab, replay: tab.key.flatMap { TabStore.loadLog($0).items.last }) }
            if view.tabs.isEmpty { view.addTab() } else { view.show(pins.count + spec.current) }
            view.present()
        }
        if windows.isEmpty {
            let view = open(app: app)
            view.addTab()
            view.present()
        }
    }

    // MARK: Session

    // `reason` is what Rewind records for the next save; later saves without one keep it.
    static func scheduleSave(reason: String? = nil) {
        if let reason { pendingReason = reason }
        pendingSave?.cancel()
        let save = DispatchWorkItem { MainActor.assumeIsolated { saveSession() } }
        pendingSave = save
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: save)
    }

    private static func saveSession() {
        guard saving, !windows.isEmpty else { return }
        let specs = all.map(\.spec)
        TabStore.saveSession(specs.allSatisfy(\.tabs.isEmpty) ? nil : SessionSpec(windows: specs))
        Recorder.record(all.flatMap(\.tabs), reason: pendingReason)
        Recorder.prune(keeping: all.flatMap(\.tabs))
        pendingReason = "layout"
    }

    // Called at quit; later closes of the dying surfaces must not overwrite the session.
    static func saveAndStop() {
        pendingSave?.cancel()
        pendingReason = "quit"
        saveSession()
        Recorder.flush()
        saving = false
    }

    // MARK: Closing

    static func lastTabClosed(in view: WindowView) {
        guard windows.count == 1 else {
            view.window?.close()
            return
        }
        // Closing every tab on purpose starts fresh next time.
        TabStore.saveSession(nil)
        saving = false
        NSApp.terminate(nil)
    }

    // The red button. On the last window it quits, which keeps the session.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if Self.windows.count == 1 {
            NSApp.terminate(nil)
            return false
        }
        let busy = tabs.flatMap(\.panes).contains { $0.surface.map(ghostty_surface_needs_confirm_quit) ?? false }
        guard busy else { return true }
        let alert = NSAlert()
        alert.messageText = "Close window?"
        alert.informativeText = "A process is still running in a pane. Closing the window will end it."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func windowWillClose(_ notification: Notification) {
        // The others closed while this one asked, so this is a quit: save while its tabs are here.
        if Self.windows.count == 1 { Self.saveAndStop() }
        shutDown()
        Self.windows.removeAll { $0 === notification.object as? NSWindow }
        Self.all.forEach { $0.refreshBar() }
        if let guest = MirrorGuest.shared, let next = Self.windows.last { guest.show(next) }
        Self.scheduleSave()
    }
}
