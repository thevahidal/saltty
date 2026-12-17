import Foundation

// Records each tab after changes settle.
@MainActor
enum Recorder {
    static let maxLines = 2000
    // One queue, so saves and prunes keep their order.
    private static let queue = DispatchQueue(label: "saltty.rewind", qos: .utility)
    private static let settings = Settings.load()
    private static var logs: [String: SnapshotLog] = [:]

    static func record(_ tabs: [PaneContainerView], reason: String) {
        guard settings.rewind else { return }
        for tab in tabs {
            var log = logs[tab.key] ?? TabStore.loadLog(tab.key)
            let added = log.add(tab.snapshot(reason: reason), limit: settings.rewindLimit)
            logs[tab.key] = log
            if added { queue.async { TabStore.saveLog(log, key: tab.key) } }
        }
    }

    // Forgets logs of tabs that are gone.
    static func prune(keeping tabs: [PaneContainerView]) {
        let keys = Set(tabs.map(\.key))
        logs = logs.filter { keys.contains($0.key) }
        queue.async { TabStore.pruneLogs(keeping: keys) }
    }

    // Waits for queued writes, so a quit doesn't lose the last moment.
    static func flush() { queue.sync {} }

    static func snapshots(of tab: PaneContainerView) -> [Snapshot] {
        (logs[tab.key] ?? TabStore.loadLog(tab.key)).items
    }
}
