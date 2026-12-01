import AppKit
import GhosttyKit

guard ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == GHOSTTY_SUCCESS else {
    fatalError("ghostty_init failed")
}

let info = ghostty_info()
let version = String(
    decoding: UnsafeRawBufferPointer(start: info.version, count: Int(info.version_len)),
    as: UTF8.self
)
print("libghostty \(version)")

let app = NSApplication.shared
app.setActivationPolicy(.regular)

let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
    styleMask: [.titled, .closable, .resizable, .miniaturizable],
    backing: .buffered,
    defer: false
)
window.title = "saltty"
window.center()
window.makeKeyAndOrderFront(nil)

app.activate()
app.run()
