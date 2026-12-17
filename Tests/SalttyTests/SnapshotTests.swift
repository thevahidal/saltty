import Foundation
import Testing
@testable import Saltty

private func snap(_ text: String, at seconds: Double = 0) -> Snapshot {
    Snapshot(time: Date(timeIntervalSince1970: seconds), reason: "test", tab: TabSpec(layout: .pane(cwd: "/", command: nil)), texts: [text])
}

@Test func snapshotsRoundTrip() throws {
    var log = SnapshotLog()
    log.add(snap("a"), limit: 10)
    let data = try JSONEncoder().encode(log)
    #expect(try JSONDecoder().decode(SnapshotLog.self, from: data) == log)
}

@Test func unchangedContentIsNotRecordedTwice() {
    var log = SnapshotLog()
    let first = log.add(snap("a", at: 1), limit: 10)
    let repeated = log.add(snap("a", at: 2), limit: 10)
    let changed = log.add(snap("b", at: 3), limit: 10)
    #expect(first && !repeated && changed)
    #expect(log.items.count == 2)
}

@Test func oldestSnapshotsDropPastTheLimit() {
    var log = SnapshotLog()
    for n in 0..<5 { log.add(snap("\(n)"), limit: 3) }
    #expect(log.items.map(\.texts) == [["2"], ["3"], ["4"]])
}

@Test func replayFileHoldsTheTextWithoutTrailingBlankLines() throws {
    let path = try #require(TabStore.replayFile("$ ls\nfile\n\n  \n"))
    let text = try String(contentsOfFile: path, encoding: .utf8)
    #expect(text.hasPrefix("$ ls\nfile\n"))
    #expect(!text.hasPrefix("$ ls\nfile\n\n"))
    #expect(TabStore.replayFile("  \n") == nil)
}

@Test func hookInputGivesAPlainSessionId() {
    #expect(CLI.hookSessionID(Data(#"{"session_id":"ab12-cd","cwd":"/"}"#.utf8)) == "ab12-cd")
    #expect(CLI.hookSessionID(Data(#"{"session_id":"a; rm -rf ~"}"#.utf8)) == nil)
    #expect(CLI.hookSessionID(Data("not json".utf8)) == nil)
    #expect(CLI.hookSessionID(Data()) == nil)
}

@Test func onlyPlainSessionIdsAreKept() {
    #expect(CLI.plainSessionID("ab-12") == "ab-12")
    #expect(CLI.plainSessionID("a b") == nil)
    #expect(CLI.plainSessionID("$(x)") == nil)
    #expect(CLI.plainSessionID(nil) == nil)
}
