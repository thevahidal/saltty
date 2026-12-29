import AppKit

extension NSWindow {
    // Open, but never seen by whoever runs the tests.
    func showOffScreen() {
        alphaValue = 0
        setFrameOrigin(NSPoint(x: -20000, y: -20000))
        orderFront(nil)
        // A sheet pulls its window back on screen, and is a window of its own.
        NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: self, queue: nil) { _ in
            MainActor.assumeIsolated { NSApp.windows.forEach { $0.alphaValue = 0 } }
        }
    }
}
