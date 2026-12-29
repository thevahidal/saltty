import AppKit
import Testing
@testable import Saltty

@Test func springComesToRestAtItsTarget() {
    var spring = Spring(0)
    spring.to = 100
    for _ in 0..<120 { spring.step(1 / 60) }
    #expect(abs(spring.x - 100) < 0.1)
}

@Test @MainActor func roundedCornersFollowTheFlip() {
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
    view.roundCorners(10, top: false)
    #expect(view.layer?.maskedCorners == [.layerMinXMinYCorner, .layerMaxXMinYCorner])
    view.roundCorners(0)
    #expect(view.layer?.masksToBounds == false)
}

@Test @MainActor func dockScrollsOnceTwoRowsAreFull() {
    // 7 fit in a row at their narrowest.
    #expect(PaneDock.rows(for: 7, in: 600) == 1)
    #expect(PaneDock.rows(for: 8, in: 600) == 2)
    #expect(PaneDock.rows(for: 15, in: 600) == 1)
    #expect(!PaneDock.scrolls(14, in: 600))
    #expect(PaneDock.scrolls(15, in: 600))
}

@Test @MainActor func dockScrollKeepsTheCurrentPaneInTheMiddle() {
    #expect(PaneDock.scroll(centering: 0, of: 57, in: 600) == 0)
    #expect(PaneDock.scroll(centering: 28, of: 57, in: 600) == 2832)
    #expect(PaneDock.scroll(centering: 57, of: 57, in: 600) == 5776)
}
