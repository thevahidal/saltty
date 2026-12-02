import Foundation

// `Saltty setup claude`: adds hooks to Claude Code's settings that report the agent's state to saltty.
enum ClaudeSetup {
    static let events = [
        ("UserPromptSubmit", "running"),
        ("Notification", "waiting"),
        ("Stop", "done"),
        ("SessionEnd", "clear"),
    ]

    static func command(binary: String, status: String) -> String {
        "[ -n \"$SALTTY_SOCKET\" ] && '\(binary)' set-status \(status) || true"
    }

    static func hooks(binary: String) -> [String: Any] {
        Dictionary(uniqueKeysWithValues: events.map { event, status in
            (event, [["hooks": [["type": "command", "command": command(binary: binary, status: status)]]]])
        })
    }

    // Adds our hooks next to the existing ones; entries already there are left alone.
    static func merged(_ settings: [String: Any], binary: String) -> [String: Any] {
        var result = settings
        var all = settings["hooks"] as? [String: Any] ?? [:]
        for (event, entries) in hooks(binary: binary) {
            var list = all[event] as? [[String: Any]] ?? []
            let ours = entries as! [[String: Any]]
            for entry in ours where !list.contains(where: { NSDictionary(dictionary: $0).isEqual(entry) }) {
                list.append(entry)
            }
            all[event] = list
        }
        result["hooks"] = all
        return result
    }

    static func json(_ object: [String: Any]) -> String {
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    // Shows what it will add, asks, then writes. Returns an exit code.
    static func run(settingsPath: String, binary: String, confirm: () -> Bool) -> Int32 {
        var settings: [String: Any] = [:]
        if let data = FileManager.default.contents(atPath: settingsPath) {
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                FileHandle.standardError.write(Data("saltty: \(settingsPath) is not a JSON object; not touching it\n".utf8))
                return 1
            }
            settings = parsed
        }
        let updated = merged(settings, binary: binary)
        if NSDictionary(dictionary: updated).isEqual(settings) {
            print("Hooks already set up in \(settingsPath).")
            return 0
        }
        print("Will add these hooks to \(settingsPath):\n")
        print(json(["hooks": hooks(binary: binary)]))
        print("\nOther settings are kept. Write the file? [y/N] ", terminator: "")
        guard confirm() else {
            print("Nothing written.")
            return 1
        }
        do {
            try FileManager.default.createDirectory(
                atPath: (settingsPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data((json(updated) + "\n").utf8).write(to: URL(filePath: settingsPath), options: .atomic)
        } catch {
            FileHandle.standardError.write(Data("saltty: \(error)\n".utf8))
            return 1
        }
        print("Done.")
        return 0
    }
}
