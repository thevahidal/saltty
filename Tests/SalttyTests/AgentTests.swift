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
    let once = ClaudeSetup.merged(existing)
    #expect(once["model"] as? String == "opus")
    #expect(once["teammateMode"] as? String == "in-process")
    let stop = (once["hooks"] as! [String: Any])["Stop"] as! [[String: Any]]
    let commands = stop.flatMap { ($0["hooks"] as! [[String: Any]]).map { $0["command"] as! String } }
    #expect(commands == ["echo hi", ClaudeSetup.command(status: "done")])
    #expect(NSDictionary(dictionary: ClaudeSetup.merged(once)).isEqual(once))
    #expect(ClaudeSetup.merged([:])["teammateMode"] as? String == "auto")
    guard case .failure = ClaudeSetup.updated("[1]") else { Issue.record("a JSON array must be refused"); return }
}

@Test func shellBlockIsAddedOnceAndReplacesTheOldOne() {
    let once = ShellSetup.added(to: "export A=1")!
    #expect(once.hasPrefix("export A=1\n\n" + ShellSetup.marker))
    #expect(ShellSetup.added(to: once) == nil)
    let old = "export A=1\n\n\(ShellSetup.oldMarker)\n[[ -n $SALTTY_BIN ]] && claude() { :; }\nexport B=2\n"
    let replaced = ShellSetup.added(to: old)!
    #expect(!replaced.contains(ShellSetup.oldMarker))
    #expect(replaced.contains("export B=2"))
    #expect(replaced.contains(ShellSetup.marker))
}

@Test func setupProposesOnlyWhatsMissingForAgentsThatExist() {
    let home = "/h"
    var files: [String: String] = [:]
    let folders: Set = ["/h/.claude", "/h/.gemini"]
    let first = Setup.changes(home: home, read: { files[$0] }, exists: { folders.contains($0) || files[$0] != nil }).changes
    #expect(Set(first.map(\.path)) == [
        "/h/.claude/settings.json", "/h/.zshrc",
        "/h/.claude/skills/saltty/SKILL.md", "/h/.agents/skills/saltty/SKILL.md", "/h/.gemini/skills/saltty/SKILL.md",
    ])
    for change in first { files[change.path] = change.contents }
    #expect(Setup.changes(home: home, read: { files[$0] }, exists: { folders.contains($0) || files[$0] != nil }).changes.isEmpty)
}
