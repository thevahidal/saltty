import AppKit
import GhosttyKit

// Dev-only: until saltty is a .app bundle, point libghostty at the resources the Zig build installed.
let resources = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "vendor/ghostty/zig-out/share/ghostty").path
setenv("GHOSTTY_RESOURCES_DIR", resources, 0)

guard ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == GHOSTTY_SUCCESS else {
    fatalError("ghostty_init failed")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)

GhosttyApp.shared = GhosttyApp()
let panes = PaneContainerView(app: GhosttyApp.shared.app)

let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
    styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
    backing: .buffered,
    defer: false
)
window.title = "saltty"
// Our own bar draws under a transparent title bar; the compact toolbar makes it tall enough.
window.titlebarAppearsTransparent = true
window.titleVisibility = .hidden
window.toolbar = NSToolbar(identifier: "saltty")
window.toolbarStyle = .unifiedCompact
window.appearance = NSAppearance(named: .darkAqua)
window.backgroundColor = Theme.window
window.contentView = WindowView(panes: panes)
window.makeFirstResponder(panes.firstPane)
window.center()
window.makeKeyAndOrderFront(nil)

app.activate()
app.run()
