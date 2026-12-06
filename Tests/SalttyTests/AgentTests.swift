import Foundation
import Testing
@testable import Saltty

@Test func nextWaitingWrapsAndSkipsSelf() {
    let s: [PaneStatus?] = [.waiting, nil, .running, .waiting]
    #expect(nextWaiting(in: s, after: 0) == 3)
    #expect(nextWaiting(in: s, after: 3) == 0)
    #expect(nextWaiting(in: s, after: -1) == 0)
    #expect(nextWaiting(in: [.done, nil], after: 0) == nil)
    #expect(nextWaiting(in: [], after: -1) == nil)
}

@Test func tabStatusUsesMostUrgent() {
    #expect([PaneStatus.done, .waiting, .running].max { $0.urgency < $1.urgency } == .waiting)
}

@Test func claudeSettingsKeepOthersReplaceOldHooksAndAreIdempotent() throws {
    let old = #"[ -n "$SALTTY_SOCKET" ] && '/x/Saltty' set-status done || true"#
    let existing: [String: Any] = [
        "model": "opus",
        "teammateMode": "in-process",
        "hooks": ["Stop": [["hooks": [["type": "command", "command": "echo hi"]]], ["hooks": [["type": "command", "command": old]]]]],
    ]
    let once = ClaudeSetup.merged(existing, bin: "/b")
    #expect(once["model"] as? String == "opus")
    #expect(once["teammateMode"] as? String == "in-process")
    let stop = (once["hooks"] as! [String: Any])["Stop"] as! [[String: Any]]
    let commands = stop.flatMap { ($0["hooks"] as! [[String: Any]]).map { $0["command"] as! String } }
    #expect(commands == ["echo hi", ClaudeSetup.command(status: "done")])
    #expect(NSDictionary(dictionary: ClaudeSetup.merged(once, bin: "/b")).isEqual(once))
    #expect(ClaudeSetup.merged([:], bin: "/b")["teammateMode"] as? String == "auto")
    guard case .failure = ClaudeSetup.updated("[1]", bin: "/b") else { Issue.record("a JSON array must be refused"); return }
}

@Test func claudeEnvPathGetsSalttysFolderOnce() {
    let settings: [String: Any] = ["env": ["PATH": "/usr/bin:/bin", "A": "1"]]
    let once = ClaudeSetup.merged(settings, bin: "/b")
    #expect((once["env"] as! [String: Any])["PATH"] as? String == "/b:/usr/bin:/bin")
    #expect((once["env"] as! [String: Any])["A"] as? String == "1")
    #expect(NSDictionary(dictionary: ClaudeSetup.merged(once, bin: "/b")).isEqual(once))
    #expect(ClaudeSetup.merged([:], bin: "/b")["env"] == nil)
}

@Test func shellBlockIsAddedOnceAndReplacesOlderOnes() {
    let once = ShellSetup.added(to: "export A=1")!
    #expect(once.hasPrefix("export A=1\n\n" + ShellSetup.marker))
    #expect(ShellSetup.added(to: once) == nil)
    let oneLine = "export A=1\n\n# saltty: Claude Code teammates open as saltty panes\n[[ -n $SALTTY_BIN ]] && claude() { :; }\nexport B=2\n"
    let block = "export A=1\n# saltty: `saltty` on PATH, and Claude Code teammates as saltty panes\nif [[ -n $SALTTY_BIN ]]; then\n  path=($SALTTY_BIN $path)\n  claude() { :; }\nfi\nexport B=2\n"
    for old in [oneLine, block] {
        let replaced = ShellSetup.added(to: old)!
        #expect(replaced.components(separatedBy: "# saltty: ").count == 2)
        #expect(replaced.contains("export A=1") && replaced.contains("export B=2"))
        #expect(!replaced.contains("claude() { :; }"))
        #expect(replaced.contains(ShellSetup.marker))
    }
}

@Test func setupProposesOnlyWhatsMissingForAgentsThatExist() {
    let home = "/h"
    var files: [String: String] = [:]
    let folders: Set = ["/h/.claude", "/h/.gemini"]
    let first = Setup.changes(home: home, read: { files[$0] }, exists: { folders.contains($0) || files[$0] != nil }).changes
    #expect(Set(first.map(\.path)) == [
        "/h/.claude/settings.json", "/h/.claude/CLAUDE.md", "/h/.zshrc",
        "/h/.claude/skills/saltty/SKILL.md", "/h/.agents/skills/saltty/SKILL.md", "/h/.gemini/skills/saltty/SKILL.md",
    ])
    for change in first { files[change.path] = change.contents }
    #expect(Setup.changes(home: home, read: { files[$0] }, exists: { folders.contains($0) || files[$0] != nil }).changes.isEmpty)
}

@Test func claudeMdBlockIsAddedOnceKeepsTheRestAndIsReplaced() {
    let added = ClaudeMdSetup.added(to: "# mine\n")!
    #expect(added.hasPrefix("# mine\n\n") && added.contains(ClaudeMdSetup.snippet))
    #expect(ClaudeMdSetup.added(to: added) == nil)
    let stale = "# mine\n\n\(ClaudeMdSetup.begin)\nold\n\(ClaudeMdSetup.end)\n# after\n"
    let replaced = ClaudeMdSetup.added(to: stale)!
    #expect(!replaced.contains("old") && replaced.contains("# after") && replaced.contains("# mine"))
}

@Test func setupFollowsAnotherClaudeFolder() {
    let paths = Setup.changes(home: "/h", claudeDir: "/h/.claude-work", read: { _ in nil }, exists: { $0 == "/h/.claude-work" }).changes.map(\.path)
    #expect(paths.contains("/h/.claude-work/settings.json"))
    #expect(paths.contains("/h/.claude-work/CLAUDE.md"))
    #expect(paths.contains("/h/.claude-work/skills/saltty/SKILL.md"))
    #expect(!paths.contains { $0.hasPrefix("/h/.claude/") })
}

@Test func launchRefreshesOnlyExistingSkillFiles() throws {
    let home = NSTemporaryDirectory() + "saltty-refresh-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: home) }
    let existing = home + "/.agents/skills/saltty/SKILL.md"
    try FileManager.default.createDirectory(atPath: (existing as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try "old".write(toFile: existing, atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(atPath: home + "/.gemini", withIntermediateDirectories: true)
    Setup.refreshSkills(home: home)
    #expect(try String(contentsOfFile: existing, encoding: .utf8) == Skill.text)
    #expect(!FileManager.default.fileExists(atPath: home + "/.gemini/skills/saltty/SKILL.md"))
}
