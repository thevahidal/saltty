import AppKit
import Testing
@testable import Saltty

// Rebuilding on every layout pass dirties the window again, until AppKit throws.
@MainActor @Test func repeatLayoutKeepsPanelSubviews() {
    for panel in [WhichKeyView(), WorktreePicker()] as [NSView] {
        panel.frame = NSRect(x: 0, y: 0, width: 880, height: 200)
        panel.layout()
        let built = panel.subviews
        panel.layout()
        #expect(!built.isEmpty)
        #expect(panel.subviews == built)
    }
}
