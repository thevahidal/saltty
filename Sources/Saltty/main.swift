import AppKit
import AVFoundation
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

// Edits the environment, which Ghostty reads only once.
let guest = MirrorGuest.shared

guard ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == GHOSTTY_SUCCESS else {
    fatalError("ghostty_init failed")
}

let control = ControlSocket()
let claudeConfigDir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { ($0 as NSString).expandingTildeInPath }
if TabStore.devHome == nil { DispatchQueue.global(qos: .utility).async { Setup.refreshSkills(claudeDir: claudeConfigDir) } }

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        WindowView.saveAndStop()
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
// Anything less would take the keyboard from the app in front as it starts.
app.setActivationPolicy(guest == nil ? .regular : .prohibited)
// Child processes (Claude Code voice) inherit this app's mic permission.
if bundled { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
if !bundled { app.applicationIconImage = NSImage(contentsOf: repo.appending(path: "assets/icon.png")) }

GhosttyApp.shared = GhosttyApp(theme: theme.path)
History.folder = TabStore.root
WindowView.restore(app: GhosttyApp.shared.app)
control.start { request, reply in MainActor.assumeIsolated { WindowView.route(request, reply: reply) } }

if let guest { guest.start() } else { app.activate() }
app.run()
