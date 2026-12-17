import Foundation

// `texts[i]` is the screen of the i-th pane in layout order; browser panes have "".
struct Snapshot: Codable, Equatable {
    var time: Date
    var reason: String
    var tab: TabSpec
    var texts: [String]

    func sameContent(as other: Snapshot) -> Bool { tab == other.tab && texts == other.texts }
}

struct SnapshotLog: Codable, Equatable {
    var items: [Snapshot] = []

    // Returns false when nothing changed since the last snapshot.
    @discardableResult
    mutating func add(_ snapshot: Snapshot, limit: Int) -> Bool {
        if let last = items.last, last.sameContent(as: snapshot) { return false }
        items.append(snapshot)
        if items.count > limit { items.removeFirst(items.count - limit) }
        return true
    }
}

// ~/.config/saltty/rewind/<key>.json, one log per tab.
extension TabStore {
    private static var rewindDir: URL { root.appending(path: "rewind") }

    static func loadLog(_ key: String) -> SnapshotLog { read(rewindDir.appending(path: "\(key).json")) ?? SnapshotLog() }

    static func saveLog(_ log: SnapshotLog, key: String) { write(log, to: rewindDir.appending(path: "\(key).json")) }
}
