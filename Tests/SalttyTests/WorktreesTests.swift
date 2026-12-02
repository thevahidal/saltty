import Testing
@testable import Saltty

private let porcelain = """
    worktree /r
    HEAD aaa
    branch refs/heads/main

    worktree /r/.claude/worktrees/x
    HEAD bbb
    branch refs/heads/x

    worktree /tmp/d
    HEAD ccc
    detached

    """

@Test func parsesPorcelain() {
    let list = parseWorktrees(porcelain)
    #expect(list.map(\.path) == ["/r", "/r/.claude/worktrees/x", "/tmp/d"])
    #expect(list.map(\.branch) == ["main", "x", nil])
    #expect(list.map(\.isMain) == [true, false, false])
}

@Test func deepestWorktreeOwnsFolder() {
    let list = parseWorktrees(porcelain)
    #expect(owner(of: "/r/Sources", in: list)?.branch == "main")
    #expect(owner(of: "/r/.claude/worktrees/x/Sources", in: list)?.branch == "x")
    #expect(owner(of: "/r2", in: list) == nil)
}

@Test func staleMeansGoneOrMergedAndMovedOn() {
    let refs = """
        main\tm1\t
        fresh\tm1\t
        done\td1\t
        gone\tg1\t[gone]
        wip\tw1\t[ahead 2]

        """
    let merged = "main\nfresh\ndone\n"
    #expect(staleBranches(refs: refs, merged: merged, main: "main") == ["done", "gone"])
}
