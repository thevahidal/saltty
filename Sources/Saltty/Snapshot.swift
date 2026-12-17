import Foundation

// `texts[i]` is the screen of the i-th pane in layout order; browser panes have "".
struct Snapshot: Codable, Equatable {
    var time: Date
    var reason: String
    var tab: TabSpec
    var texts: [String]
    // Claude session per pane, nil for none.
    var sessions: [String?] = []

    func sameContent(as other: Snapshot) -> Bool { tab == other.tab && texts == other.texts && sessions == other.sessions }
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

    static func saveLog(_ log: SnapshotLog, key: String) { write(log, to: rewindDir.appending(path: "\(key).json"), pretty: false) }

    static func pruneLogs(keeping keys: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(at: rewindDir, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" && !keys.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // A file for a pane to show before its prompt; nil when there was nothing on screen.
    static func replayFile(_ text: String) -> String? {
        let body = text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        guard !body.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: "saltty-replay-\(UUID().uuidString).txt")
        let note = "\u{1b}[2m--- restored from the last session ---\u{1b}[0m\n"
        do { try (body + "\n" + note).write(to: url, atomically: true, encoding: .utf8) } catch { return nil }
        return url.path
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
