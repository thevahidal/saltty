import AppKit
import Testing
@testable import Saltty

private let screen = ["~/a main", "> ls", "one", "two", "", "~/b main", "> false", "", "~/b main", "> "]
private let ls = CommandBlock(row: 1, line: "> ls", exitCode: 0), failed = CommandBlock(row: 6, line: "> false", exitCode: 1)

@Test func outputStopsBeforeATwoRowPrompt() {
    #expect(CommandBlocks.output(of: 1, next: 6) { screen[$0] } == 2..<4)
    #expect(CommandBlocks.output(of: 6, next: 9) { screen[$0] } == 7..<7)
    // One row prompts, with a program's rows right above.
    let plain = ["> ls", "one", "> "]
    #expect(CommandBlocks.output(of: 0, next: 2) { plain[$0] } == 1..<2)
}

@Test func commandsAreFoundAfterRowsMove() {
    let moved = ["x", "y"] + screen
    #expect(CommandBlocks.locate([ls, failed], in: moved).map(\.row) == [3, 8])
    #expect(CommandBlocks.locate([ls, failed], in: Array(screen.dropFirst(3))).map(\.row) == [3])
    #expect(CommandBlocks.locate([ls, failed], in: [""]).isEmpty)
}

@Test func copyModeStepsThroughCommands() {
    var mode = CopyMode(lines: screen, height: 5, top: 5, row: 9, col: 0, commands: [ls, failed], prompt: 9)
    _ = mode.key("K")
    #expect(mode.row == 6)
    _ = mode.key("K")
    #expect(mode.row == 1)
    guard case .send(let text) = mode.key("a") else { Issue.record("nothing sent"); return }
    #expect(text == "> ls\none\ntwo")
    _ = mode.key("o")
    guard case .yank(let output) = mode.key("y") else { Issue.record("nothing yanked"); return }
    #expect(output == "one\ntwo")
    _ = mode.key("J")
    #expect(mode.row == 6)
}

@Test func scrubbingPicksTheNearestMoment() {
    var cursor = RewindCursor(count: 5)
    cursor.scrub(to: 0.3)
    #expect(cursor.index == 1)
    cursor.scrub(to: 9)
    #expect(cursor.index == 4)
}

@Test @MainActor func peekShowsTextAtItsLine() throws {
    let page = PeekView.page("a\n<b>\nc", title: "x", line: 2)
    #expect(page.contains("<div id=\"here\"><i>2</i>&lt;b&gt;</div>"))
    let target = Target(row: 0, col: 0, text: "/tmp", kind: .path(line: nil))
    #expect(PeekView(target, in: nil, profile: nil) == nil)
}
