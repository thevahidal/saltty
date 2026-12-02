import AppKit
import GhosttyKit

let arguments = Array(CommandLine.arguments.dropFirst())
switch (CommandLine.arguments[0] as NSString).lastPathComponent {
case "tmux": exit(Tmux.run(arguments))
case "open": exit(OpenShim.run(arguments))
case "saltty-browser": exit(CLI.run(["browser", "open"] + arguments.prefix(1)) ?? 1)
// The lowercase link on PATH is only ever the CLI; it never starts a second app.
case "saltty": exit(CLI.run(arguments) ?? CLI.usageFailure())
default: break
}
if let code = CLI.run(arguments) { exit(code) }

// Saltty.app carries its resources; `swift run` reads them from the repo.
let bundled = Bundle.main.bundleURL.pathExtension == "app"
let repo = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let resources = bundled ? Bundle.main.resourceURL! : repo
let ghosttyResources = resources.appending(path: bundled ? "ghostty" : "vendor/ghostty/zig-out/share/ghostty")
let theme = resources.appending(path: bundled ? "theme" : "Sources/Saltty/Resources/theme")
setenv("GHOSTTY_RESOURCES_DIR", ghosttyResources.path, 0)

guard ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == GHOSTTY_SUCCESS else {
    fatalError("ghostty_init failed")
}

let control = ControlSocket()

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        (window.contentView as? WindowView)?.saveAndStop()
        control.stop()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard ghostty_app_needs_confirm_quit(GhosttyApp.shared.app) else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit saltty?"
        alert.informativeText = "A process is still running in a pane. Quitting will end it."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
if !bundled { app.applicationIconImage = NSImage(contentsOf: repo.appending(path: "assets/icon.png")) }

GhosttyApp.shared = GhosttyApp(theme: theme.path)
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
let content = WindowView(app: GhosttyApp.shared.app)
window.contentView = content
content.panes.restoreFocus()
control.start { request, reply in MainActor.assumeIsolated { content.handleControl(request, reply: reply) } }
window.center()
window.makeKeyAndOrderFront(nil)

app.activate()
app.run()
