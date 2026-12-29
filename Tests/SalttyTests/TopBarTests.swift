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

@MainActor private func screen(_ x: CGFloat, y: CGFloat = 18, in window: NSWindow) -> NSPoint {
    window.convertPoint(toScreen: NSPoint(x: x, y: y))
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
    bar.track(screen(start + 2, in: window), down: true)
    #expect(moves.isEmpty)
    #expect(!bar.cancelDrag())
    bar.track(screen(500, in: window), down: true)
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
    bar.track(screen(x, y: -200, in: window), down: true)
    #expect(torn == 1)
    #expect(second.isHidden)
    bar.track(screen(x, y: -200, in: window), down: false)
    #expect(dropped == 1)
    #expect(!second.isHidden)
}

@MainActor @Test func paneDroppedOnTheBarPicksATabOrANewOne() throws {
    let (bar, window) = threeTabs()
    let second = try tab(2, of: bar)
    #expect(bar.spot(at: screen(second.frame.midX, in: window)) == .tab(1))
    #expect(bar.spot(at: screen(550, in: window)) == .newTab(3))
    #expect(bar.spot(at: screen(550, y: -50, in: window)) == nil)
}

@MainActor @Test func spotsDontMoveWithTheGapAndTheSpacesBetweenTabsMakeOne() throws {
    let (bar, window) = threeTabs()
    let first = try tab(1, of: bar).frame, second = try tab(2, of: bar).frame
    #expect(bar.spot(at: screen(first.minX - 4, in: window)) == .newTab(0))
    #expect(bar.spot(at: screen(first.maxX + 1, in: window)) == .newTab(1))
    bar.mark(.newTab(1))
    #expect(bar.spot(at: screen(second.midX, in: window)) == .tab(1))
}

@MainActor @Test func tabClosingUnderAMarkedGapIsSafe() {
    let (bar, _) = threeTabs()
    bar.mark(.newTab(3))
    bar.show(tabs: [(1, "one", false, nil)], current: 0, branch: nil)
    bar.layoutSubtreeIfNeeded()
}

@MainActor @Test func closeShowsOnTheCurrentTabAndUnderThePointer() throws {
    let (bar, window) = threeTabs()
    var closed: [Int] = [], selected: [Int] = []
    bar.onClose = { closed.append($0) }
    bar.onSelect = { selected.append($0) }
    let first = try tab(1, of: bar), second = try tab(2, of: bar)
    func hit(_ tab: TabView) -> NSView? { bar.hitTest(NSPoint(x: tab.frame.maxX - 13, y: 18)) }
    #expect(hit(second) === second)
    second.mouseEntered(with: try mouse(.mouseMoved, x: second.frame.midX, in: window))
    (hit(second) as? NSButton)?.performClick(nil)
    (hit(first) as? NSButton)?.performClick(nil)
    #expect(closed == [1, 0] && selected.isEmpty)
    second.mouseExited(with: try mouse(.mouseMoved, x: 0, in: window))
    #expect(hit(second) === second)
}

@MainActor @Test func currentTabIsInViewHoweverManyThereAre() throws {
    let (bar, window) = threeTabs()
    withExtendedLifetime(window) {
        for current in [21, 10, 0, 21] {
            bar.show(tabs: (0..<22).map { ($0, "a folder", false, nil) }, current: current, branch: "main")
            bar.layoutSubtreeIfNeeded()
            let shown = bar.subviews.compactMap { $0 as? TabView }.filter { !$0.isHidden }
            #expect(shown.contains { $0.id == current })
            #expect(shown.allSatisfy { $0.frame.minX >= bar.leftInset - 1 && $0.frame.maxX <= bar.bounds.width })
        }
    }
}

@MainActor @Test func currentTabStaysInViewAsItGrows() throws {
    let (bar, window) = threeTabs()
    withExtendedLifetime(window) {
        for (status, branch) in [(nil, "main"), (PaneStatus.running, "main"), (.running, "a-much-longer-branch-name")] {
            bar.show(tabs: (0..<22).map { ($0, "a folder", false, $0 == 21 ? status : nil) }, current: 21, branch: branch)
            bar.layoutSubtreeIfNeeded()
            #expect(bar.subviews.contains { ($0 as? TabView)?.id == 21 && !$0.isHidden })
        }
    }
}

@MainActor @Test func dropsLandOnlyWhereTabsShow() throws {
    let (bar, window) = threeTabs()
    for current in [0, 10, 21] {
        bar.show(tabs: (0..<22).map { ($0, "a folder", false, nil) }, current: current, branch: nil)
        bar.layoutSubtreeIfNeeded()
        let shown = bar.subviews.compactMap { $0 as? TabView }.filter { !$0.isHidden }.map(\.id).sorted()
        let first = try #require(shown.first), last = try #require(shown.last)
        #expect(bar.spot(at: screen(5, in: window)) == .newTab(first))
        #expect(bar.spot(at: screen(595, in: window)) == .newTab(last + 1))
        #expect(bar.index(at: screen(5, in: window)) == first)
        #expect(bar.index(at: screen(595, in: window)) == last + 1)
    }
}
