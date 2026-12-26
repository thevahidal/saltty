import AppKit

// A worktree and branch of its own for an agent to do one thing in.
enum AgentTask {
    struct Failure: Error { let reason: String }

    // "Fix the login bug!" is `fix-the-login-bug`; at most five words.
    static func slug(_ text: String) -> String {
        let words = text.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.prefix(5)
        let slug = String(words.joined(separator: "-").prefix(40)).trimmingCharacters(in: ["-"])
        return slug.isEmpty ? "task" : slug
    }

    // Branches off what the main worktree has checked out. Returns the new worktree's path.
    static func start(_ text: String, in dir: String) throws -> String {
        guard let main = git(["worktree", "list", "--porcelain"], in: dir).map(parseWorktrees)?.first else { throw Failure(reason: "This folder isn't in a git repository.") }
        let folder = URL(filePath: main.path).resolvingSymlinksInPath().path + "/.claude/worktrees/"
        let base = slug(text)
        let name = ([base] + (2...99).map { "\(base)-\($0)" }).first {
            !FileManager.default.fileExists(atPath: folder + $0) && git(["rev-parse", "--verify", "-q", "refs/heads/\($0)"], in: main.path) == nil
        }
        guard let name else { throw Failure(reason: "There are already 99 tasks called \(base).") }
        ignore(".claude/worktrees/", in: main.path)
        let result = runGit(["worktree", "add", "-b", name, folder + name, "HEAD"], in: main.path)
        guard result.ok else { throw Failure(reason: result.error) }
        return folder + name
    }

    // In this clone only, so worktrees don't show up as untracked files.
    private static func ignore(_ pattern: String, in repo: String) {
        guard git(["check-ignore", "-q", pattern + "x"], in: repo) == nil,
              let path = git(["rev-parse", "--path-format=absolute", "--git-path", "info/exclude"], in: repo)?.trimmingCharacters(in: .newlines) else { return }
        let old = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? (old + (old.isEmpty || old.hasSuffix("\n") ? "" : "\n") + pattern + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    // A shell that's still starting cuts a typed line at 1024 bytes, so a long task goes through a file.
    static func command(_ agent: String, _ text: String) -> String {
        let line = "\(agent) \(shellQuote(text))"
        let file = FileManager.default.temporaryDirectory.appending(path: "saltty-task-\(UUID().uuidString)")
        guard line.utf8.count > 700, (try? Data(text.utf8).write(to: file)) != nil else { return line }
        return "\(agent) \"$(cat \(shellQuote(file.path)); rm \(shellQuote(file.path)))\""
    }

    // What to run beside the agent, such as a dev server: `git config saltty.dev "npm run dev"`.
    static func devCommand(in dir: String) -> String? {
        git(["config", "saltty.dev"], in: dir)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
}

// Merges a worktree's branch into what the main one has checked out. Returns what went wrong; then nothing changed.
func mergeWorktree(_ worktree: Worktree, into main: Worktree) -> String? {
    guard let branch = worktree.branch, let target = main.branch else { return "both need a branch" }
    if git(["status", "--porcelain"], in: worktree.path)?.isEmpty != true { return "commit its changes first" }
    if git(["status", "--porcelain", "--untracked-files=no"], in: main.path)?.isEmpty != true { return "\(target) has uncommitted changes" }
    let merging = { git(["rev-parse", "-q", "--verify", "MERGE_HEAD"], in: main.path) != nil }
    if merging() { return "\(target) is in the middle of another merge" }
    let result = runGit(["merge", "--no-edit", branch], in: main.path)
    if result.ok { return nil }
    // It never began, say because a new file is in the way.
    guard merging() else { return result.error.split(separator: "\n").first.map(String.init) ?? "git failed" }
    _ = runGit(["merge", "--abort"], in: main.path)
    return "it conflicts with \(target), so nothing was merged"
}

extension WindowView {
    func startTask() {
        guard let dir = (panes.focused ?? panes.mainPane).pwd, git(["rev-parse", "--git-dir"], in: dir) != nil else { return NSSound.beep() }
        show(PalettePanel(placeholder: "what should the agent do?") { [weak self] text in
            guard !text.isEmpty else { return [] }
            return [PaletteRow(title: "Start in a worktree of its own", detail: AgentTask.slug(text)) { self?.begin(text, in: dir) }]
        })
    }

    // Git runs off the main thread; checking out a big repo takes a while.
    private func begin(_ text: String, in dir: String) {
        let agent = settings.agent
        DispatchQueue.global().async { [weak self] in
            let result = Swift.Result { try AgentTask.start(text, in: dir) }
            let dev = AgentTask.devCommand(in: dir)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, !self.tabs.isEmpty else { return }
                    switch result {
                    case .failure(let error):
                        let alert = NSAlert()
                        alert.messageText = "The task didn't start"
                        alert.informativeText = (error as? AgentTask.Failure)?.reason ?? error.localizedDescription
                        alert.runModal()
                        self.panes.restoreFocus()
                    case .success(let path):
                        self.addTab(spec: TabSpec(name: text.count > 32 ? text.prefix(31) + "…" : text, layout: .pane(cwd: path, command: AgentTask.command(agent, text))), nextToCurrent: true)
                        let pane = self.panes.mainPane
                        // Saved with the tab, it would start the task over on every launch.
                        pane.command = nil
                        if let dev { self.panes.split(pane, .right, cwd: path, command: dev, focus: false) }
                    }
                }
            }
        }
    }
}
