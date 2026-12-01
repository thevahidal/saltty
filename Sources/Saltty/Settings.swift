import Foundation

// What h/j/k/l do when there's no pane further that way.
enum PaneEdge: String {
    case stop, wrap, split
}

// ~/.config/saltty/config, in Ghostty's `key = value` style. Read once at launch.
struct Settings {
    var paneEdge = PaneEdge.stop

    static func load() -> Settings {
        var settings = Settings()
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/saltty/config")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return settings }
        for line in text.split(whereSeparator: \.isNewline) {
            let content = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            let parts = content.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "pane-edge":
                if let value = PaneEdge(rawValue: parts[1]) {
                    settings.paneEdge = value
                } else {
                    print("saltty config: pane-edge must be stop, wrap or split, not \(parts[1])")
                }
            default:
                print("saltty config: unknown key \(parts[0])")
            }
        }
        return settings
    }
}
