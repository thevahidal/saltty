import Foundation

// `saltty setup`: everything saltty adds to other tools' config. Shows it all, then writes on one yes.
enum Setup {
    struct Change: Equatable {
        let path: String
        let why: String
        let contents: String
    }

    // An agent's skills folder, used when the folder named first exists (nil: always).
    static let skillFolders: [(needs: String?, skills: String)] = [
        (".claude", ".claude/skills"), // Claude's entry follows claudeDir
        (nil, ".agents/skills"), // Codex, and other agents that share it
        (".gemini", ".gemini/skills"),
        (".config/opencode", ".config/opencode/skills"),
        (".cursor", ".cursor/skills"),
        (".copilot", ".copilot/skills"),
        (".config/goose", ".config/goose/skills"),
    ]

    static func skillPaths(home: String, claudeDir: String, exists: (String) -> Bool) -> [String] {
        skillFolders.compactMap { folder in
            let isClaude = folder.needs == ".claude"
            guard folder.needs.map({ exists(isClaude ? claudeDir : home + "/" + $0) }) ?? true else { return nil }
            return (isClaude ? claudeDir + "/skills" : home + "/" + folder.skills) + "/saltty/SKILL.md"
        }
    }

    // On launch: brings skill files setup already wrote up to date. Never creates one.
    static func refreshSkills(home: String = NSHomeDirectory(), claudeDir: String? = nil) {
        let fm = FileManager.default
        for path in skillPaths(home: home, claudeDir: claudeDir ?? home + "/.claude", exists: { fm.fileExists(atPath: $0) }) {
            guard let old = fm.contents(atPath: path), String(decoding: old, as: UTF8.self) != Skill.text else { continue }
            try? Data(Skill.text.utf8).write(to: URL(filePath: path), options: .atomic)
        }
    }

    static func changes(home: String, claudeDir: String? = nil, read: (String) -> String?, exists: (String) -> Bool) -> (changes: [Change], notes: [String]) {
        let claudeDir = claudeDir ?? home + "/.claude"
        var changes: [Change] = []
        var notes: [String] = []
        func propose(_ path: String, _ why: String, _ contents: String?) {
            if let contents, contents != read(path) { changes.append(Change(path: path, why: why, contents: contents)) }
        }

        if exists(claudeDir) {
            let path = claudeDir + "/settings.json"
            switch ClaudeSetup.updated(read(path), bin: ControlSocket.bin) {
            case .success(let text): propose(path, "Claude Code: agent state on tabs, teammates as panes inside saltty", text)
            case .failure(let error): notes.append("\(path): \(error.text); not touching it")
            }
        }
        if exists(claudeDir) {
            let path = claudeDir + "/CLAUDE.md"
            propose(path, "Claude Code: use saltty's browser pane, not a Chrome MCP, inside saltty", ClaudeMdSetup.added(to: read(path) ?? ""))
        }
        propose(home + "/.zshrc", "zsh: saltty's commands (`saltty`, `open`, `tmux`) first on PATH in saltty shells, and the `claude()` wrapper", ShellSetup.added(to: read(home + "/.zshrc") ?? ""))
        for path in skillPaths(home: home, claudeDir: claudeDir, exists: exists) {
            propose(path, "skill: how agents use saltty's panes and browser", Skill.text)
        }
        return (changes, notes)
    }

    static func run(home: String = NSHomeDirectory(), claudeDir: String? = nil, confirm: () -> Bool) -> Int32 {
        let fm = FileManager.default
        let (changes, notes) = Self.changes(
            home: home, claudeDir: claudeDir,
            read: { fm.contents(atPath: $0).map { String(decoding: $0, as: UTF8.self) } },
            exists: { fm.fileExists(atPath: $0) })
        notes.forEach { print("Note: \($0)") }
        guard !changes.isEmpty else {
            print("Everything is already set up.")
            return 0
        }
        print("saltty setup will write:\n")
        for change in changes { print("  \(change.path)\n      \(change.why)") }
        if changes.contains(where: { $0.path.hasSuffix("settings.json") }) {
            print("\nClaude Code settings: adds\n" + ClaudeSetup.json(ClaudeSetup.additions).indented)
            print("  removes saltty's older hooks if there are any, and puts \(ControlSocket.bin) first in `env.PATH`")
            print("  if you set one (that PATH replaces the shell's, so saltty's commands would be missing). Other settings are kept.")
        }
        if changes.contains(where: { $0.path.hasSuffix(".zshrc") }) {
            print("\nAppended to ~/.zshrc (replacing saltty's older block if there is one):\n" + ShellSetup.snippet.indented)
        }
        if changes.contains(where: { $0.path.hasSuffix("CLAUDE.md") }) {
            print("\nAppended to Claude Code's CLAUDE.md (replacing saltty's block if there is one):\n" + ClaudeMdSetup.snippet.indented)
        }
        if changes.contains(where: { $0.path.hasSuffix("SKILL.md") }) {
            print("\nThe skill file:\n" + Skill.text.indented)
        }
        print("\nWrite these? [y/N] ", terminator: "")
        guard confirm() else {
            print("Nothing written.")
            return 1
        }
        for change in changes {
            do {
                try fm.createDirectory(atPath: (change.path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try Data(change.contents.utf8).write(to: URL(filePath: change.path), options: .atomic)
            } catch {
                FileHandle.standardError.write(Data("saltty: can't write \(change.path): \(error)\n".utf8))
                return 1
            }
        }
        print("Done. Shells already open don't have the zsh changes yet: run `exec zsh` in them, or open a new pane.")
        return 0
    }
}

struct SetupError: Error { let text: String }

// Claude Code's settings: hooks that report the agent's state, and teammates as panes.
enum ClaudeSetup {
    static let events = [
        ("UserPromptSubmit", "running"),
        ("Notification", "waiting"),
        ("Stop", "done"),
        ("SessionEnd", "clear"),
    ]

    // Through $SALTTY_BIN, so the hooks keep working wherever saltty is built, and do nothing outside it.
    static func command(status: String) -> String {
        #"[ -n "$SALTTY_BIN" ] && "$SALTTY_BIN/saltty" set-status \#(status) || true"#
    }

    static var hooks: [String: Any] {
        Dictionary(uniqueKeysWithValues: events.map { event, status in
            (event, [["hooks": [["type": "command", "command": command(status: status)]]]])
        })
    }

    // `auto` makes panes only where Claude thinks it's in tmux: inside saltty's `claude()` wrapper, or real tmux.
    static var additions: [String: Any] { ["hooks": hooks, "teammateMode": "auto"] }

    // Adds our hooks next to the existing ones and drops saltty's older ones. A teammateMode already set is kept.
    // A PATH in `env` replaces the shell's in every session, so saltty's folder goes in front of it.
    static func merged(_ settings: [String: Any], bin: String) -> [String: Any] {
        var result = settings
        var all = settings["hooks"] as? [String: Any] ?? [:]
        for (event, entries) in hooks {
            var list = (all[event] as? [[String: Any]] ?? []).filter { !isOld($0) }
            for entry in entries as! [[String: Any]] where !list.contains(where: { NSDictionary(dictionary: $0).isEqual(entry) }) {
                list.append(entry)
            }
            all[event] = list
        }
        result["hooks"] = all
        if result["teammateMode"] == nil { result["teammateMode"] = "auto" }
        if var env = result["env"] as? [String: Any], let path = env["PATH"] as? String,
           !path.split(separator: ":").contains(Substring(bin)) {
            env["PATH"] = bin + ":" + path
            result["env"] = env
        }
        return result
    }

    // An entry from earlier saltty versions, which named the binary's path.
    private static func isOld(_ entry: [String: Any]) -> Bool {
        let commands = (entry["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
        return !commands.isEmpty && commands.allSatisfy { $0.contains("$SALTTY_SOCKET") && $0.contains("set-status") }
    }

    // The new file's text, or why it can't be changed.
    static func updated(_ text: String?, bin: String) -> Result<String, SetupError> {
        var settings: [String: Any] = [:]
        if let text, !text.isEmpty {
            guard let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                return .failure(SetupError(text: "not a JSON object"))
            }
            settings = parsed
        }
        let merged = merged(settings, bin: bin)
        // Unchanged settings keep their exact text.
        if let text, NSDictionary(dictionary: merged).isEqual(settings) { return .success(text) }
        return .success(json(merged) + "\n")
    }

    static func json(_ object: [String: Any]) -> String {
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

// ~/.zshrc: inside saltty only, saltty's commands first on PATH, and `claude` run as if inside tmux
// so teammates become panes. saltty's `tmux` answers only when $TMUX is saltty's.
enum ShellSetup {
    static let marker = "# saltty: its commands on PATH, and Claude Code teammates as saltty panes"
    static let snippet = """
        \(marker)
        if [[ -n $SALTTY_BIN ]]; then
          path=($SALTTY_BIN $path)
          claude() { TMUX="$SALTTY_SOCKET,0,0" TMUX_PANE="%$SALTTY_PANE_ID" CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1 command claude "$@" }
        fi
        """

    // nil when the current block is already there. Older saltty blocks are replaced.
    static func added(to rc: String) -> String? {
        guard !rc.contains(marker) else { return nil }
        var lines = rc.components(separatedBy: "\n")
        while let old = lines.firstIndex(where: { $0.hasPrefix("# saltty: ") }) {
            let next = old + 1 < lines.count ? lines[old + 1] : ""
            let end = next.hasPrefix("if ") ? (lines[old...].firstIndex(of: "fi") ?? old + 1) : old + 1
            lines.removeSubrange(old...min(end, lines.count - 1))
        }
        let kept = lines.joined(separator: "\n")
        return kept + (kept.isEmpty || kept.hasSuffix("\n") ? "" : "\n") + "\n" + snippet + "\n"
    }
}

// ~/.claude/CLAUDE.md: a marked block steering Claude to saltty's browser pane.
enum ClaudeMdSetup {
    static let begin = "<!-- saltty:begin -->"
    static let end = "<!-- saltty:end -->"
    static let snippet = """
        \(begin)
        # saltty
        In saltty (`$TERM_PROGRAM=saltty`), use the saltty skill and `saltty browser` for every browser task (open, view, test, click, fill). Don't use plain `open` or a Chrome MCP.
        \(end)
        """

    // nil when the current block is already there.
    static func added(to text: String) -> String? {
        if let start = text.range(of: begin), let stop = text.range(of: end, range: start.upperBound..<text.endIndex) {
            let updated = text.replacingCharacters(in: start.lowerBound..<stop.upperBound, with: snippet)
            return updated == text ? nil : updated
        }
        return text + (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + (text.isEmpty ? "" : "\n") + snippet + "\n"
    }
}

private extension String {
    var indented: String { components(separatedBy: "\n").map { "    " + $0 }.joined(separator: "\n") }
}
