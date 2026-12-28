import AppKit
import Testing
@testable import Saltty

@Test func bareHostGetsHttps() {
    #expect(browserURL(from: "example.com/a")?.absoluteString == "https://example.com/a")
}

@Test func localhostGetsHttp() {
    #expect(browserURL(from: "localhost:3000")?.absoluteString == "http://localhost:3000")
}

@Test func fullURLIsKept() {
    #expect(browserURL(from: " https://example.com ")?.absoluteString == "https://example.com")
}

@Test func emptyOrSpacedTextIsNotAURL() {
    #expect(browserURL(from: "") == nil)
    #expect(browserURL(from: "not a url") == nil)
}

@Test func homeBecomesTilde() {
    let home = NSHomeDirectory()
    #expect(abbreviatingHome(home) == "~")
    #expect(abbreviatingHome(home + "/dev/x") == "~/dev/x")
    #expect(abbreviatingHome("/tmp") == "/tmp")
}

@Test func headerShowsOnlyWithSplits() {
    #expect(PaneHeaderView.height(paneCount: 1) == 0)
    #expect(PaneHeaderView.height(paneCount: 2) > 0)
}

@MainActor @Test func narrowBrowserHeaderNeverOverlaps() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let header = PaneHeaderView(pane: BrowserPane(url: try #require(URL(string: "about:blank"))))
    window.contentView!.addSubview(header)
    for (width, typing) in (80...600).flatMap({ [($0, false), ($0, true)] }) {
        if typing { header.editAddress() } else { window.makeFirstResponder(nil) }
        header.frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: 60)
        header.update(index: 10, focused: false)
        header.layoutSubtreeIfNeeded()
        // Buttons, plus the box around the address.
        let shown = header.subviews.filter { !$0.isHidden && ($0 is NSButton || type(of: $0) == NSView.self) && $0.frame.height > 2 }
        for (i, a) in shown.enumerated() {
            for b in shown[(i + 1)...] { #expect(!a.frame.intersects(b.frame), "at \(width), typing \(typing): \(a.frame) \(b.frame)") }
        }
    }
    // Typing an address still works where there is no room to show it.
    header.frame.size.width = 122
    header.layoutSubtreeIfNeeded()
    header.editAddress()
    header.layoutSubtreeIfNeeded()
    let field = try #require(header.subviews.compactMap { $0 as? NSTextField }.first { $0.isEditable })
    let editor = try #require(field.currentEditor())
    #expect(field.frame.width > 50)
    #expect(editor.convert(editor.bounds, to: field).width > 40)
}
