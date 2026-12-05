import Foundation
import Testing
@testable import Saltty

private let env = ["SALTTY_PANE_ID": "4", "SALTTY_SOCKET": "/tmp/s"]

private func plan(_ args: [String]) -> Tmux.Plan { Tmux.parse(args, environment: env) }

@Test func tmuxVersionAndOwnPane() {
    #expect(plan(["-V"]) == .done("tmux 3.5 (saltty)"))
    #expect(plan(["-S", "/tmp/s", "display-message", "-p", "#{pane_id}"]) == .done("%4"))
    #expect(plan(["display-message", "-t", "%9", "-p", "#{window_id}"])
        == .request(Request(cmd: "pane-info", pane: 9), .window))
}

@Test func tmuxListPanesOfAWindow() {
    #expect(plan(["list-panes", "-t", "@2", "-F", "#{pane_id}"])
        == .request(Request(cmd: "list-panes", pane: 4, args: ["tab": "2"]), .panes))
}

@Test func tmuxSplitsLikeClaude() {
    #expect(plan(["split-window", "-d", "-t", "%4", "-h", "-l", "70%", "-P", "-F", "#{pane_id}", "--", "cat"])
        == .request(Request(cmd: "split", pane: 4, args: ["direction": "auto", "fallback": "right"]), .pane))
    #expect(plan(["split-window", "-t", "%7", "-v", "-P", "-F", "#{pane_id}", "--", "cat"])
        == .request(Request(cmd: "split", pane: 7, args: ["direction": "auto", "fallback": "down", "focus": "1"]), .pane))
}

@Test func tmuxRespawnTypesTheCommand() {
    #expect(plan(["respawn-pane", "-k", "-t", "%5", "--", "env", "A=b c", "claude", "--it's"])
        == .request(Request(cmd: "send-keys", pane: 5, args: ["text": #"'env' 'A=b c' 'claude' '--it'\''s'"#, "enter": "1"]), nil))
    #expect(plan(["respawn-pane", "-k", "-t", "%5", "--", "cd /x && claude"])
        == .request(Request(cmd: "send-keys", pane: 5, args: ["text": "cd /x && claude", "enter": "1"]), nil))
}

@Test func tmuxRespawnSendsALongCommandThroughAFile() throws {
    let command = "echo " + String(repeating: "x", count: 2000)
    guard case .request(let request, _) = plan(["respawn-pane", "-k", "-t", "%5", "--", command]) else {
        Issue.record("expected a request")
        return
    }
    let text = try #require(request.args["text"])
    #expect(text.hasPrefix(". '") && text.utf8.count < 1000)
    let file = String(text.dropFirst(3).dropLast())
    defer { try? FileManager.default.removeItem(atPath: file) }
    #expect(try String(contentsOfFile: file, encoding: .utf8) == "rm -f '\(file)'\n\(command)\n")
}

@Test func tmuxTitlesAndKills() {
    #expect(plan(["select-pane", "-t", "%5", "-T", "researcher"])
        == .request(Request(cmd: "set-title", pane: 5, args: ["title": "researcher"]), nil))
    #expect(plan(["kill-pane", "-t", "%5"]) == .request(Request(cmd: "close", pane: 5), nil))
}

@Test func tmuxIgnoresLooksAndRefusesTheRest() {
    #expect(plan(["set-option", "-p", "-t", "%5", "pane-border-style", "fg=red"]) == .done(""))
    #expect(plan(["show-options", "-Av", "-t", "%5", "default-shell"]) == .done(""))
    #expect(plan(["select-layout", "-t", "@1", "main-vertical"]) == .done(""))
    #expect(plan(["resize-pane", "-t", "%4", "-x", "30%"]) == .done(""))
    guard case .fail = plan(["-L", "claude-swarm-1", "has-session", "-t", "x"]) else { Issue.record("-L should fail"); return }
    guard case .fail = plan(["attach"]) else { Issue.record("attach should fail"); return }
}
