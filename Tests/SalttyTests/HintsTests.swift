import Foundation
import Testing
@testable import Saltty

private func texts(_ line: String) -> [String] { Hints.find(in: [line]).map(\.text) }

@Test func findsHashesInGitLog() {
    let found = Hints.find(in: ["a3f9e21 Add leader key sequences", "91fe3c2 Initial commit"])
    #expect(found == [
        Target(row: 0, col: 0, text: "a3f9e21", kind: .hash),
        Target(row: 1, col: 0, text: "91fe3c2", kind: .hash),
    ])
}

@Test func skipsWordsAndNumbersThatLookHex() {
    #expect(texts("added deadbeef 1234567 to the cafe") == [])
}

@Test func findsFileLineInCompilerError() {
    let found = Hints.find(in: ["Sources/TermCore/CopyMode.swift:42:17: error: cannot find 'selection'"])
    #expect(found == [Target(row: 0, col: 0, text: "Sources/TermCore/CopyMode.swift:42:17", kind: .path(line: 42))])
}

@Test func findsBareFileWithLine() {
    #expect(Hints.find(in: ["Updated the call site at CopyMode.swift:42 to use it."]).map(\.kind) == [.path(line: 42)])
    #expect(texts("Updated the call site at CopyMode.swift:42 to use it.") == ["CopyMode.swift:42"])
}

@Test func findsUrlsAndPathsWithoutDoubling() {
    #expect(texts("keybind reference: https://ghostty.org/docs/config/keybind.") == ["https://ghostty.org/docs/config/keybind"])
    #expect(texts("notes: ~/dev/term/docs/libghostty.md, and ./build") == ["~/dev/term/docs/libghostty.md", "./build"])
    #expect(texts("(see /usr/local/bin)") == ["/usr/local/bin"])
}

@Test func columnsCountCharacters() {
    #expect(Hints.find(in: ["● Read Sources/A.swift"]).first?.col == 7)
}

@Test func joinsAPathWrappedWithAnIndent() {
    let lines = ["● Everything is in /Users/me/dev/perso", "  nal/even-split/promo/, regenerated"]
    let full = "/Users/me/dev/personal/even-split/promo"
    #expect(Hints.find(in: lines, width: 40) { $0 == full } == [
        Target(row: 0, col: 19, text: full, kind: .path(line: nil), tail: .init(col: 2, count: 20)),
    ])
}

@Test func leavesRowsApartWhenTheJoinedPathIsMissingOrShortOfTheEdge() {
    let lines = ["see docs/a.md", "and more"]
    #expect(Hints.find(in: lines, width: 13).map(\.text) == ["docs/a.md"])
    #expect(Hints.find(in: lines, width: 80) { _ in true }.map(\.text) == ["docs/a.md"])
}

@Test func neverJoinsAUrlToTheNextRow() {
    let lines = ["see https://x.org", "Then run it"]
    #expect(Hints.find(in: lines, width: 17) { _ in true }.map(\.text) == ["https://x.org"])
}

@Test func leavesALineNumberApartFromANumberOnTheNextRow() {
    let lines = ["at src/a.swift:1", "2 tests failed"]
    #expect(Hints.find(in: lines, width: 16) { _ in true }.map(\.text) == ["src/a.swift:1"])
}

@Test func labelsAreUniqueAndNeverPrefixes() {
    #expect(Hints.labels(3) == ["a", "s", "d"])
    for count in [15, 16, 100] {
        let labels = Hints.labels(count)
        #expect(labels.count == count)
        #expect(Set(labels).count == count)
        for a in labels { #expect(!labels.contains { $0 != a && $0.hasPrefix(a) }) }
    }
}

@Test func hintModePicksAcrossPanesAndCopiesWithShift() {
    let a = Target(row: 0, col: 0, text: "a3f9e21", kind: .hash)
    let b = Target(row: 2, col: 4, text: "https://x.org", kind: .url)
    var mode = HintMode(targets: [[a], [], [b]])
    #expect(mode.panes.map { $0.map(\.label) } == [["a"], [], ["s"]])
    #expect(mode.key("x") == .stay)
    #expect(mode.key("s") == .pick(pane: 2, b, copy: false))
    #expect(mode.key("A") == .pick(pane: 0, a, copy: true))
    #expect(mode.key("\u{1b}") == .exit)
}

@Test func hintModeTwoLetterLabels() {
    let targets = (0..<20).map { Target(row: $0, col: 0, text: "x/\($0)", kind: .path(line: nil)) }
    var mode = HintMode(targets: [targets])
    #expect(mode.key("S") == .stay)
    #expect(mode.typed == "s")
    #expect(mode.key("d") == .pick(pane: 0, targets[17], copy: true))
}

@Test func hintModeWithNothingExits() {
    var mode = HintMode(targets: [[]])
    #expect(mode.key("a") == .exit)
}

@Test func resolvesPathsAgainstThePaneFolder() {
    #expect(Hints.resolve("Sources/A.swift:42:17", in: "/repo") == "/repo/Sources/A.swift")
    #expect(Hints.resolve("./build", in: "/repo/x") == "/repo/x/build")
    #expect(Hints.resolve("../b.md:3", in: "/repo/x") == "/repo/b.md")
    #expect(Hints.resolve("/usr/bin", in: nil) == "/usr/bin")
    #expect(Hints.resolve("~/dev", in: nil) == NSHomeDirectory() + "/dev")
    #expect(Hints.resolve("a/b", in: nil) == nil)
}

@Test func editCommandQuotesThePath() {
    #expect(Hints.editCommand(path: "/r/A.swift", line: 42) == "${EDITOR:-nvim} +42 '/r/A.swift'")
    #expect(Hints.editCommand(path: "/r/it's", line: nil) == #"${EDITOR:-nvim} '/r/it'\''s'"#)
}

@Test func pickedPathsOpenWhereTheyCanBeRead() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func file(_ name: String, _ data: Data, mode: Int = 0o644) throws -> String {
        let path = folder.appending(path: name).path
        #expect(FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: mode]))
        return path
    }
    let text = Data("let a = 1\n".utf8), binary = Data([0x50, 0x4B, 0, 0])
    let open = { (path: String, line: Int?) in Hints.opener(for: path, line: line, isFolder: false) }
    #expect(open(try file("shot.PNG", binary), nil) == .pane)
    #expect(open(try file("table.csv", text), nil) == .pane)
    #expect(open(try file("table2.csv", text), 3) == .editor)
    #expect(open(try file("main.ts", text), nil) == .editor)
    #expect(open(try file("data.json", text), nil) == .editor)
    #expect(open(try file("run.sh", text, mode: 0o755), nil) == .editor)
    #expect(open(try file("report.docx", binary), nil) == .app)
    #expect(open(try file("tool", binary, mode: 0o755), nil) == .reveal)
    #expect(Hints.opener(for: folder.path, line: nil, isFolder: true) == .finder)
    // Nothing that could run something goes to its app.
    for name in ["x.terminal", "x.fileloc", "x.jar", "unknown.bin"] {
        #expect(open(try file(name, binary), nil) == .reveal)
    }
    let app = folder.appending(path: "Evil.app")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    #expect(Hints.opener(for: app.path, line: nil, isFolder: true) == .reveal)
    let pipe = folder.appending(path: "pipe.csv").path
    #expect(mkfifo(pipe, 0o644) == 0)
    #expect(open(pipe, nil) == .reveal)
    #expect(open(try file("voice.m4a", binary), nil) == .pane)
}
