import Foundation
import Testing
@testable import Saltty

@Test func cursorStartsNewestAndStaysInRange() {
    var cursor = RewindCursor(count: 5)
    #expect(cursor.index == 4)
    cursor.step(1)
    #expect(cursor.index == 4)
    cursor.step(-10)
    #expect(cursor.index == 0)
    cursor.last()
    #expect(cursor.index == 4)
    cursor.first()
    #expect(cursor.index == 0)
}

@Test func savedLayoutsSplitInHalvesInLayoutOrder() {
    let layout = LayoutSpec.split(axis: .horizontal, first: .pane(cwd: nil, command: nil),
                                  second: .split(axis: .vertical, first: .pane(cwd: nil, command: nil), second: .browser(url: "https://x.org")))
    let frames = paneFrames(layout, in: CGRect(x: 0, y: 0, width: 108, height: 58), gap: 8)
    #expect(frames == [
        CGRect(x: 0, y: 0, width: 50, height: 58),
        CGRect(x: 58, y: 0, width: 50, height: 25),
        CGRect(x: 58, y: 33, width: 50, height: 25),
    ])
}

@Test func momentsAreListedAndShown() {
    let snapshot = Snapshot(time: Date(timeIntervalSince1970: 0), reason: "command", tab: TabSpec(layout: .pane(cwd: nil, command: nil)), texts: ["$ ls"])
    #expect(describeMoments([]) == "no moments yet")
    #expect(describeMoments([snapshot]).hasSuffix("command  1 pane"))
    #expect(describeMoment(snapshot) == "--- pane 1 ---\n$ ls")
}

@Test func parseRewind() throws {
    #expect(try CLI.parse(["rewind", "list"], pane: 1).args["action"] == "list")
    #expect(try CLI.parse(["rewind", "show", "3"], pane: 1).args["n"] == "3")
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["rewind", "show"], pane: 1) }
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["rewind"], pane: 1) }
}
