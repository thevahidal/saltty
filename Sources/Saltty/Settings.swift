import Foundation

// What h/j/k/l do when there's no pane further that way.
enum PaneEdge: String {
    case stop, wrap, split
}

// How the window is drawn: panes as cards with gaps, or edge to edge.
enum Look: String {
    case floating, refined
}

// ~/.config/saltty/config, in Ghostty's `key = value` style. Read once at launch.
struct Settings {
    var paneEdge = PaneEdge.stop
    var look = Look.floating
    // Reopen the last session's tabs on launch.
    var restore = true
    // `open <url>` in saltty shells opens the browser pane instead of the default browser.
    var openInPane = true
    // ⌘h and ⌘l walk a browser pane's tabs before leaving it; false moves between panes only.
    var browserTabsAsPanes = true
    // ⌘t in a browser pane opens a browser tab; false opens a saltty tab.
    var browserNewTab = true
    // j k d u f in pages.
    var browserVimKeys = true
    // Browser logins are kept apart per profile; `browserProfile` is the one when no `profile` line matches.
    var browserProfile: String?
    // Where non-addresses typed in the address bar go; `%s` is the text. nil does nothing.
    var searchEngine: String? = "https://duckduckgo.com/?q=%s"
    var profiles: [(name: String, claudeDir: String)] = []
    // What a new task runs, with the task as its argument.
    var agent = "claude"
    // Rewind keeps up to `rewindLimit` snapshots per tab.
    var rewind = true
    var rewindLimit = 50

    // The profile for a Claude config folder (`$CLAUDE_CONFIG_DIR`).
    func profile(forClaudeDir dir: String?) -> String? {
        guard let dir else { return browserProfile }
        let path = URL(filePath: (dir as NSString).expandingTildeInPath).standardizedFileURL.path
        return profiles.first { $0.claudeDir == path }?.name ?? browserProfile
    }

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
            case "look":
                if let value = Look(rawValue: parts[1]) {
                    settings.look = value
                } else {
                    print("saltty config: look must be floating or refined, not \(parts[1])")
                }
            case "restore":
                if let value = Bool(parts[1]) {
                    settings.restore = value
                } else {
                    print("saltty config: restore must be true or false, not \(parts[1])")
                }
            case "open-in-pane":
                if let value = Bool(parts[1]) {
                    settings.openInPane = value
                } else {
                    print("saltty config: open-in-pane must be true or false, not \(parts[1])")
                }
            case "browser-tabs-as-panes":
                if let value = Bool(parts[1]) {
                    settings.browserTabsAsPanes = value
                } else {
                    print("saltty config: browser-tabs-as-panes must be true or false, not \(parts[1])")
                }
            case "rewind":
                if let value = Bool(parts[1]) {
                    settings.rewind = value
                } else {
                    print("saltty config: rewind must be true or false, not \(parts[1])")
                }
            case "rewind-limit":
                if let value = Int(parts[1]), value > 0 {
                    settings.rewindLimit = value
                } else {
                    print("saltty config: rewind-limit must be a positive number, not \(parts[1])")
                }
            case "search-engine":
                settings.searchEngine = ["off", "none"].contains(parts[1]) ? nil : parts[1]
            case "browser-new-tab":
                if let value = Bool(parts[1]) {
                    settings.browserNewTab = value
                } else {
                    print("saltty config: browser-new-tab must be true or false, not \(parts[1])")
                }
            case "agent":
                settings.agent = parts[1]
            case "browser-vim-keys":
                if let value = Bool(parts[1]) {
                    settings.browserVimKeys = value
                } else {
                    print("saltty config: browser-vim-keys must be true or false, not \(parts[1])")
                }
            case "browser-profile":
                settings.browserProfile = parts[1]
            case "profile":
                let words = parts[1].split(separator: " ", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if words.count == 2 {
                    let path = URL(filePath: (words[1] as NSString).expandingTildeInPath).standardizedFileURL.path
                    settings.profiles.append((words[0], path))
                } else {
                    print("saltty config: profile needs a name and a Claude config folder")
                }
            default:
                print("saltty config: unknown key \(parts[0])")
            }
        }
        return settings
    }
}
