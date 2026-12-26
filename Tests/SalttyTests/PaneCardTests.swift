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
