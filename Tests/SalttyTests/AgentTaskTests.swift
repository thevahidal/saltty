import Foundation
import Testing
@testable import Saltty

@Test func taskSlugIsShortAndSafe() {
    #expect(AgentTask.slug("Fix the login bug on Safari, please!") == "fix-the-login-bug-on")
    #expect(AgentTask.slug("../../etc; rm -rf ~") == "etc-rm-rf")
    #expect(AgentTask.slug("🙂") == "task")
}

@Test func taskGetsItsOwnWorktreeAndMergesBack() throws {
    let repo = try Repo(commit: ["a": "1\n"])
    let first = try AgentTask.start("Fix it", in: repo.path)
    // From inside a task, the next one still sits beside it.
    let second = try AgentTask.start("Fix it", in: first)
    #expect(first == repo.path + "/.claude/worktrees/fix-it")
    #expect(second == repo.path + "/.claude/worktrees/fix-it-2")
    #expect(repo.git("status", "--porcelain") == "")

    try Data("2\n".utf8).write(to: URL(filePath: first + "/a"))
    let trees = try #require(listWorktrees(in: repo.path))
    let task = try #require(trees.first { $0.path == first })
    #expect(mergeWorktree(task, into: trees[0]) == "commit its changes first")
    _ = runGit(["commit", "-qam", "two"], in: first)
    try repo.write("a", "dirty\n")
    #expect(mergeWorktree(task, into: trees[0])?.hasSuffix("has uncommitted changes") == true)
    repo.git("checkout", "a")
    #expect(mergeWorktree(task, into: trees[0]) == nil)
    #expect(repo.read("a") == "2\n")

    // A conflict leaves main as it was.
    try Data("3\n".utf8).write(to: URL(filePath: second + "/a"))
    _ = runGit(["commit", "-qam", "three"], in: second)
    let other = try #require(trees.first { $0.path == second })
    #expect(mergeWorktree(other, into: trees[0])?.hasPrefix("it conflicts") == true)
    #expect(repo.read("a") == "2\n")
    #expect(repo.git("status", "--porcelain") == "")
}

@Test func taskReadsTheReposDevCommand() throws {
    let repo = try Repo(commit: ["a": "1\n"])
    #expect(AgentTask.devCommand(in: repo.path) == nil)
    repo.git("config", "saltty.dev", "npm run dev")
    #expect(AgentTask.devCommand(in: repo.path) == "npm run dev")
}

@Test func longTasksGoThroughAFile() throws {
    #expect(AgentTask.command("claude", "it's") == "claude " + shellQuote("it's"))
    let text = String(repeating: "it's $HOME \"x\" `y` ", count: 200) + "end"
    let command = AgentTask.command("printf %s", text)
    #expect(command.utf8.count < 700)
    let process = Process(), out = Pipe()
    process.executableURL = URL(filePath: "/bin/zsh")
    process.arguments = ["-fc", command]
    process.standardOutput = out
    try process.run()
    #expect(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == text)
}

@Test func mergeLeavesAMergeInProgressAlone() throws {
    let repo = try Repo(commit: ["a": "1\n"])
    let task = try AgentTask.start("Fix it", in: repo.path)
    try Data("2\n".utf8).write(to: URL(filePath: task + "/a"))
    _ = runGit(["commit", "-qam", "two"], in: task)
    try repo.write("a", "3\n")
    repo.git("commit", "-qam", "three")
    repo.git("merge", "fix-it")
    repo.git("checkout", "--ours", "a")
    repo.git("add", "a")
    let trees = try #require(listWorktrees(in: repo.path))
    #expect(mergeWorktree(try #require(trees.last), into: trees[0])?.contains("another merge") == true)
    #expect(repo.git("rev-parse", "-q", "--verify", "MERGE_HEAD") != "")
}

@Test @MainActor func choicesAreSeenOnlyWhenOneIsMarked() {
    #expect(TerminalView.showsChoices(["Do you want to?", " ❯ 1. Yes", "   2. No"]))
    #expect(TerminalView.showsChoices(["│ › 2) No"]))
    #expect(!TerminalView.showsChoices(["1. first", "❯ fix 2. things"]))
}
