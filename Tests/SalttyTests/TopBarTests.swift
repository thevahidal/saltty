import AppKit
import Testing
@testable import Saltty

@MainActor @Test func plusSitsAfterTheLastTabAndAsksForOne() throws {
    let bar = TopBar(frame: NSRect(x: 0, y: 0, width: 600, height: 36))
    var asked = 0
    bar.onNew = { asked += 1 }
    bar.show(tabs: [("one", false, nil), ("two", false, nil)], current: 0, branch: nil)
    bar.layoutSubtreeIfNeeded()
    let plus = try #require(bar.subviews.compactMap { $0 as? NSButton }.first)
    let last = try #require(bar.subviews.compactMap { $0 as? TabView }.map(\.frame.maxX).max())
    #expect(plus.frame.minX >= last)
    plus.performClick(nil)
    #expect(asked == 1)
}
