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
