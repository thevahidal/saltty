import Foundation

struct Worktree: Equatable {
    var path: String
    var branch: String?
    var isMain = false
    var dirty = false
    var stale = false
}

// Parses `git worktree list --porcelain`; git lists the main worktree first.
func parseWorktrees(_ porcelain: String) -> [Worktree] {
    var list: [Worktree] = []
    for block in porcelain.components(separatedBy: "\n\n") {
        var worktree: Worktree?
        for line in block.split(separator: "\n") {
            if line.hasPrefix("worktree ") {
                worktree = Worktree(path: String(line.dropFirst(9)), isMain: list.isEmpty)
            } else if line.hasPrefix("branch refs/heads/") {
                worktree?.branch = String(line.dropFirst(18))
            }
        }
        if let worktree { list.append(worktree) }
    }
    return list
}

// The worktree whose folder holds `pwd`; the deepest wins because linked worktrees can sit inside the main one.
func owner(of pwd: String, in worktrees: [Worktree]) -> Worktree? {
    let pwd = URL(filePath: pwd).resolvingSymlinksInPath().path
    return worktrees
        .filter { pwd == $0.path || pwd.hasPrefix($0.path + "/") }
        .max { $0.path.count < $1.path.count }
}

func listWorktrees(in dir: String) -> [Worktree]? {
    guard let text = git(["worktree", "list", "--porcelain"], in: dir) else { return nil }
    var list = parseWorktrees(text)
    let main = list.first?.branch
    let refs = git(["for-each-ref", "--format=%(refname:short)\t%(objectname)\t%(upstream:track)", "refs/heads"], in: dir) ?? ""
    let merged = main.flatMap { git(["branch", "--merged", $0, "--format=%(refname:short)"], in: dir) } ?? ""
    let stale = staleBranches(refs: refs, merged: merged, main: main)
    for i in list.indices {
        list[i].path = URL(filePath: list[i].path).resolvingSymlinksInPath().path
        list[i].dirty = git(["status", "--porcelain"], in: list[i].path).map { !$0.isEmpty } ?? false
        list[i].stale = !list[i].isMain && list[i].branch.map(stale.contains) == true
    }
    return list
}

// Stale: the remote branch is gone (a merged PR's branch is deleted), or it is merged into main and has moved on from it.
// A branch sitting at main's tip is a fresh one, not a merged one.
func staleBranches(refs: String, merged: String, main: String?) -> Set<String> {
    let rows = refs.split(separator: "\n", omittingEmptySubsequences: true).map { $0.split(separator: "\t", omittingEmptySubsequences: false) }
    let mainTip = rows.first { $0.first.map(String.init) == main }?.dropFirst().first
    let mergedNames = Set(merged.split(separator: "\n").map(String.init))
    var stale: Set<String> = []
    for row in rows where row.count == 3 {
        let name = String(row[0])
        if row[2].contains("gone") || (mergedNames.contains(name) && row[1] != mainTip) { stale.insert(name) }
    }
    stale.remove(main ?? "")
    return stale
}

func removeWorktree(_ worktree: Worktree, from main: Worktree) -> String? {
    let result = runGit(["worktree", "remove", worktree.path], in: main.path)
    return result.ok ? nil : result.error.split(separator: "\n").first.map(String.init) ?? "git failed"
}

func git(_ arguments: [String], in dir: String) -> String? {
    let result = runGit(arguments, in: dir)
    return result.ok ? String(decoding: result.output, as: UTF8.self) : nil
}

func runGit(_ arguments: [String], in dir: String, environment: [String: String] = [:]) -> (ok: Bool, output: Data, error: String) {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/git")
    process.arguments = ["-C", dir] + arguments
    process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    let out = Pipe()
    let err = Pipe()
    process.standardOutput = out
    process.standardError = err
    do { try process.run() } catch { return (false, Data(), "\(error)") }
    // Both at once: git stops when either pipe is full.
    nonisolated(unsafe) var error = Data()
    let errors = DispatchSemaphore(value: 0)
    // Not a shared queue, which can be out of threads.
    Thread.detachNewThread {
        error = err.fileHandleForReading.readDataToEndOfFile()
        errors.signal()
    }
    let output = out.fileHandleForReading.readDataToEndOfFile()
    errors.wait()
    process.waitUntilExit()
    return (process.terminationStatus == 0, output, String(decoding: error, as: UTF8.self))
}
