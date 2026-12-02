import Foundation
import Testing
@testable import Saltty

@Test func nextWaitingWrapsAndSkipsSelf() {
    let s: [PaneStatus?] = [.waiting, nil, .running, .waiting]
    #expect(nextWaiting(in: s, after: 0) == 3)
    #expect(nextWaiting(in: s, after: 3) == 0)
    #expect(nextWaiting(in: s, after: -1) == 0)
    #expect(nextWaiting(in: [.done, nil], after: 0) == nil)
    #expect(nextWaiting(in: [], after: -1) == nil)
}

@Test func tabStatusUsesMostUrgent() {
    #expect([PaneStatus.done, .waiting, .running].max { $0.urgency < $1.urgency } == .waiting)
}

@Test func setupKeepsExistingAndIsIdempotent() {
    let existing: [String: Any] = [
        "model": "opus",
        "hooks": ["Stop": [["hooks": [["type": "command", "command": "echo hi"]]]]],
    ]
    let once = ClaudeSetup.merged(existing, binary: "/x/Saltty")
    #expect(once["model"] as? String == "opus")
    let stop = (once["hooks"] as! [String: Any])["Stop"] as! [[String: Any]]
    #expect(stop.count == 2)
    #expect(NSDictionary(dictionary: ClaudeSetup.merged(once, binary: "/x/Saltty")).isEqual(once))
}

@Test func shellWrapperIsAddedOnce() {
    let once = ShellSetup.added(to: "export A=1")!
    #expect(once.hasPrefix("export A=1\n\n" + ShellSetup.marker))
    #expect(ShellSetup.added(to: once) == nil)
    #expect(ShellSetup.added(to: "")!.hasPrefix("\n" + ShellSetup.marker))
}
