import AppKit
import Testing
@testable import Saltty

@MainActor @Test func paneDragIsCancelledWhenItsTabLeavesTheWindow() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [], backing: .buffered, defer: false)
    let tab = NSView(frame: window.frame)
    let header = PaneHeaderView(pane: NSView())
    tab.addSubview(header)
    window.contentView?.addSubview(tab)
    var events: [String] = []
    header.onDrag = { drag in
        if case .moved = drag { events.append("moved") }
        if case .cancelled = drag { events.append("cancelled") }
    }
    let mouse = { (type: NSEvent.EventType, x: CGFloat) in
        try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 10), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    header.mouseDown(with: try mouse(.leftMouseDown, 10))
    header.track(window.convertPoint(toScreen: NSPoint(x: 40, y: 10)), down: true)
    tab.removeFromSuperview()
    #expect(events == ["moved", "cancelled"])
}
