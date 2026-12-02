import Testing
@testable import Saltty

@Test func cmdShiftLetterSplits() {
    var leader = LeaderController()
    for (key, direction) in [("H", Direction.left), ("J", .down), ("K", .up), ("L", .right)] {
        guard case .perform(.split(let d)) = leader.key(key, cmdOnly: false, cmdShift: true) else {
            Issue.record("\(key) did not split")
            continue
        }
        #expect(d == direction)
    }
}

@Test func cmdShiftOtherKeyPasses() {
    var leader = LeaderController()
    guard case .pass = leader.key("W", cmdOnly: false, cmdShift: true) else {
        Issue.record("expected pass")
        return
    }
}
