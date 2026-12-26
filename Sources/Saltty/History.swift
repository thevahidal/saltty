import Foundation

struct Visit: Codable, Equatable {
    let url: String
    var title: String
    var count: Int
    var last: Date
}

// Pages visited in one profile's browser panes, for the address bar.
@MainActor
final class History {
    static let limit = 1000
    private static var open: [String?: History] = [:]
    private static let queue = DispatchQueue(label: "saltty.history", qos: .utility)
    // Set by the app; without it, as in tests, history is only in memory.
    static var folder: URL?
    private let file: URL?
    private(set) var visits: [Visit]

    init(file: URL?) {
        self.file = file
        visits = file.flatMap { TabStore.read($0) } ?? []
    }

    static func of(_ profile: String?) -> History {
        if let history = open[profile] { return history }
        let name = profile.map { "browser-history-" + $0.replacingOccurrences(of: "/", with: "_") } ?? "browser-history"
        let history = History(file: folder?.appending(path: "\(name).json"))
        open[profile] = history
        return history
    }

    func add(_ url: URL, title: String, at time: Date = Date()) {
        guard ["http", "https"].contains(url.scheme) else { return }
        let address = url.absoluteString
        if let index = visits.firstIndex(where: { $0.url == address }) {
            visits[index].count += 1
            visits[index].last = time
            if !title.isEmpty { visits[index].title = title }
        } else {
            visits.append(Visit(url: address, title: title, count: 1, last: time))
        }
        if visits.count > Self.limit, let oldest = visits.indices.min(by: { visits[$0].last < visits[$1].last }) { visits.remove(at: oldest) }
        save()
    }

    // WebKit has a page's title only some time after it loaded.
    func rename(_ url: URL, to title: String) {
        guard !title.isEmpty, let index = visits.firstIndex(where: { $0.url == url.absoluteString }), visits[index].title != title else { return }
        visits[index].title = title
        save()
    }

    private func save() {
        guard let file else { return }
        let visits = visits
        Self.queue.async { TabStore.write(visits, to: file, pretty: false) }
    }

    // Every word must be in the address or title. Addresses that start with the text come first, then the most visited.
    func matches(_ text: String, limit: Int = 6) -> [Visit] {
        let text = text.lowercased()
        let words = text.split(separator: " ")
        guard !words.isEmpty else { return [] }
        let hits = visits.filter { visit in
            let all = (visit.url + " " + visit.title).lowercased()
            return words.allSatisfy { all.contains($0) }
        }
        let rank = { (visit: Visit) in (shortAddress(visit.url).lowercased().hasPrefix(text) ? 1 : 0, visit.count, visit.last) }
        return Array(hits.sorted { rank($0) > rank($1) }.prefix(limit))
    }
}

// Without the scheme and `www.`, as people type it.
func shortAddress(_ address: String) -> String {
    let rest = address.components(separatedBy: "://").last ?? address
    return rest.hasPrefix("www.") ? String(rest.dropFirst(4)) : rest
}
