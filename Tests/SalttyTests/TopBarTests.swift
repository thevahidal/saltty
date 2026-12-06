import AppKit
import Testing
@testable import Saltty

@MainActor private func threeTabs() -> (bar: TopBar, window: NSWindow) {
    let bar = TopBar(frame: NSRect(x: 0, y: 0, width: 600, height: 36))
    let window = NSWindow(contentRect: bar.frame, styleMask: [], backing: .buffered, defer: false)
    window.contentView = bar
    bar.show(tabs: [(1, "one", false, nil), (2, "two", false, nil), (3, "three", false, nil)], current: 0, branch: nil)
    bar.layoutSubtreeIfNeeded()
    return (bar, window)
}

@MainActor private func tab(_ id: Int, of bar: TopBar) throws -> TabView {
    try #require(bar.subviews.compactMap { $0 as? TabView }.first { $0.id == id })
}

@MainActor private func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat = 18, in window: NSWindow) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
}

@MainActor @Test func plusSitsAfterTheLastTabAndAsksForOne() throws {
    let (bar, _) = threeTabs()
    var asked = 0
    bar.onNew = { asked += 1 }
    let plus = try #require(bar.subviews.compactMap { $0 as? NSButton }.first)
    #expect(plus.frame.minX >= (try tab(3, of: bar)).frame.maxX)
    plus.performClick(nil)
    #expect(asked == 1)
}

@MainActor @Test func draggedTabFollowsThePointerAndEscPutsItBack() throws {
    let (bar, window) = threeTabs()
    let first = try tab(1, of: bar)
    var moves: [Int] = []
    bar.onMove = { moves.append($0) }
    let start = first.frame.minX + 10
    first.mouseDown(with: try mouse(.leftMouseDown, x: start, in: window))
    first.mouseDragged(with: try mouse(.leftMouseDragged, x: start + 2, in: window))
    #expect(moves.isEmpty)
    #expect(!bar.cancelDrag())
    first.mouseDragged(with: try mouse(.leftMouseDragged, x: 500, in: window))
    #expect(first.frame.minX == 490)
    #expect(moves == [2])
    #expect(bar.cancelDrag())
    #expect(moves == [2, 0])
}

@MainActor @Test func tabDraggedOffTheBarIsTornOffAndDropped() throws {
    let (bar, window) = threeTabs()
    let second = try tab(2, of: bar)
    var torn = 0, dropped = 0
    bar.onTear = { _ in torn += 1 }
    bar.onDrop = { _ in dropped += 1 }
    let x = second.frame.midX
    second.mouseDown(with: try mouse(.leftMouseDown, x: x, in: window))
    second.mouseDragged(with: try mouse(.leftMouseDragged, x: x, y: -200, in: window))
    #expect(torn == 1)
    #expect(second.isHidden)
    second.mouseUp(with: try mouse(.leftMouseUp, x: x, y: -200, in: window))
    #expect(dropped == 1)
    #expect(!second.isHidden)
}

@MainActor @Test func paneDroppedOnTheBarPicksATabOrANewOne() throws {
    let (bar, window) = threeTabs()
    let second = try tab(2, of: bar)
    let screen = { (x: CGFloat, y: CGFloat) in window.convertPoint(toScreen: NSPoint(x: x, y: y)) }
    #expect(bar.spot(at: screen(second.frame.midX, 18)) == .tab(1))
    #expect(bar.spot(at: screen(550, 18)) == .newTab)
    #expect(bar.spot(at: screen(550, -50)) == nil)
}
