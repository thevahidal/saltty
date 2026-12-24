import AppKit
import Testing
@testable import Saltty

@MainActor @Test func browserTabReordersInItsStripAndTearsOffBelowIt() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 200), styleMask: [], backing: .buffered, defer: false)
    let strip = BrowserTabStrip(frame: NSRect(x: 0, y: 100, width: 600, height: BrowserTabStrip.height))
    window.contentView?.addSubview(strip)
    let pages = [BrowserView(url: nil), BrowserView(url: nil), BrowserView(url: nil)]
    strip.show(pages.map { ($0, "tab") }, current: 0)
    strip.layoutSubtreeIfNeeded()
    let first = try #require(strip.subviews.first { !($0 is NSButton) })

    var moves: [[Int]] = [], events: [String] = []
    strip.onMove = { moves.append([$0, $1]) }
    strip.onTear = { page, drag in
        #expect(page === pages[0])
        switch drag {
        case .moved: events.append("moved")
        case .dropped: events.append("dropped")
        case .cancelled: events.append("cancelled")
        }
    }
    let mouse = { (type: NSEvent.EventType, x: CGFloat, y: CGFloat) in
        try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    first.mouseDown(with: try mouse(.leftMouseDown, 20, 112))
    first.mouseDragged(with: try mouse(.leftMouseDragged, 370, 112))
    // A title change mid-drag keeps the dragged view.
    strip.show(pages.map { ($0, "new title") }, current: 0)
    #expect(first.superview === strip)
    first.mouseUp(with: try mouse(.leftMouseUp, 370, 112))
    #expect(moves == [[0, 2]] && events.isEmpty)

    first.mouseDown(with: try mouse(.leftMouseDown, 20, 112))
    first.mouseDragged(with: try mouse(.leftMouseDragged, 20, 20))
    first.mouseUp(with: try mouse(.leftMouseUp, 20, 20))
    #expect(events == ["moved", "dropped"])

    events = []
    first.mouseDown(with: try mouse(.leftMouseDown, 20, 112))
    first.mouseDragged(with: try mouse(.leftMouseDragged, 20, 20))
    #expect(strip.cancelDrag())
    first.mouseUp(with: try mouse(.leftMouseUp, 20, 20))
    #expect(events == ["moved", "cancelled"])
}

@MainActor @Test func attachedTabGoesWhereItWasDropped() {
    let pane = BrowserPane(urls: [URL(string: "about:blank")!, URL(string: "about:blank")!])
    let page = BrowserView(url: nil)
    pane.attach(page, at: 1)
    #expect(pane.pages[1] === page && pane.current == 1)
}
