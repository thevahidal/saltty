import AppKit

extension NSWindow {
    // Open, but never seen by whoever runs the tests. Needs a borderless window: macOS pulls others back on screen.
    func showOffScreen() {
        setFrameOrigin(NSPoint(x: -20000, y: -20000))
        orderFront(nil)
    }
}
