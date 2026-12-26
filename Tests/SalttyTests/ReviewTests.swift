import AppKit
import Testing
import WebKit
@testable import Saltty

struct Repo {
    let path: String

    // With settings that change what git prints, as some people have.
    init(commit files: [String: String] = [:]) throws {
        Review.folder = FileManager.default.temporaryDirectory.appending(path: "saltty-test-undone")
        let dir = FileManager.default.temporaryDirectory.appending(path: "saltty-review-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        path = dir.resolvingSymlinksInPath().path
        git("init", "-q")
        for (key, value) in [("user.name", "t"), ("user.email", "t@t"), ("commit.gpgsign", "false"), ("core.hooksPath", "/dev/null"), ("diff.noprefix", "true"),
                             ("diff.suppressBlankEmpty", "true"), ("apply.whitespace", "fix"), ("color.ui", "always")] { git("config", key, value) }
        guard !files.isEmpty else { return }
        for (name, text) in files { try write(name, text) }
        git("add", ".")
        git("commit", "-qm", "one")
    }

    @discardableResult func git(_ arguments: String...) -> String { String(decoding: runGit(arguments, in: path).output, as: UTF8.self) }
    func write(_ name: String, _ text: String) throws { try Data(text.utf8).write(to: URL(filePath: path).appending(path: name)) }
    func read(_ name: String) -> String? { (try? Data(contentsOf: URL(filePath: path).appending(path: name))).map { String(decoding: $0, as: UTF8.self) } }
    var review: Review { get throws { try #require(Review.url(for: path).flatMap(Review.init)) } }
}

private let numbers = (1...30).map(String.init)

@Test func reviewSplitsChangesIntoPartsAndUndoesOne() throws {
    let repo = try Repo(commit: ["my file.txt": numbers.joined(separator: "\n") + "\n"])
    var lines = numbers
    lines[1] = "two  "
    lines[27] = "twenty-eight"
    let edited = lines.joined(separator: "\n") + "\n"
    try repo.write("my file.txt", edited)
    let review = try repo.review
    let parts = try #require(review.hunks())
    #expect(parts.map(\.file) == ["my file.txt", "my file.txt"])
    #expect(parts[0].lines.filter { !$0.kind.isEmpty } == [.init(kind: "del", number: 2, text: "2"), .init(kind: "add", number: 2, text: "two  ")])

    let patch = try review.undo(parts[1].id)
    #expect(repo.read("my file.txt") == edited.replacingOccurrences(of: "twenty-eight", with: "28"))
    // What's left is the same part as before.
    #expect(review.hunks()?.map(\.id) == [parts[0].id])
    try review.takeBack(patch)
    #expect(repo.read("my file.txt") == edited)
}

@Test func reviewKeepsAPartsIdWhenLinesMove() throws {
    let repo = try Repo(commit: ["a": numbers.joined(separator: "\n") + "\n"])
    var lines = numbers
    lines[27] = "x"
    try repo.write("a", lines.joined(separator: "\n") + "\n")
    let id = try #require(try repo.review.hunks()?.first?.id)
    try repo.write("a", "new\n" + lines.joined(separator: "\n") + "\n")
    #expect(try repo.review.hunks()?.last?.id == id)
}

@Test func reviewRefusesToUndoAPartThatChanged() throws {
    let repo = try Repo(commit: ["a": "1\n"])
    try repo.write("a", "2\n")
    let id = try #require(try repo.review.hunks()?.first?.id)
    try repo.write("a", "3\n")
    #expect(throws: Review.Failure.self) { try repo.review.undo(id) }
    #expect(repo.read("a") == "3\n")
}

@Test func reviewRefusesToTakeBackOverNewWork() throws {
    let repo = try Repo(commit: ["a": "1\n"])
    try repo.write("a", "2\n")
    let review = try repo.review
    let patch = try review.undo(try #require(review.hunks()?.first?.id))
    try repo.write("a", "3\n")
    #expect(throws: Review.Failure.self) { try review.takeBack(patch) }
    #expect(repo.read("a") == "3\n")
}

@Test func reviewHandlesNewDeletedStagedAndOddFiles() throws {
    let repo = try Repo(commit: ["gone": "bye\n", "crlf": "a\r\nb\r\n", "bytes": "x", "staged": "1\n"])
    try repo.write("new é.txt", "no newline at the end")
    try FileManager.default.removeItem(atPath: repo.path + "/gone")
    try repo.write("crlf", "a\r\nc\r\n")
    try Data([0, 1, 2, 0xff]).write(to: URL(filePath: repo.path + "/bytes"))
    try repo.write("staged", "2\n")
    repo.git("add", "staged")
    let status = repo.git("status", "--porcelain")
    let review = try repo.review
    let parts = Dictionary(uniqueKeysWithValues: try #require(review.hunks()).map { ($0.file, $0) })
    #expect(Set(parts.keys) == ["gone", "crlf", "bytes", "staged", "new é.txt"])
    #expect(parts["new é.txt"]?.title == "new file")
    #expect(parts["gone"]?.title == "deleted")
    // Looking changes nothing.
    #expect(repo.git("status", "--porcelain") == status)
    #expect(throws: Review.Failure.self) { try review.undo(parts["bytes"]!.id) }

    let patches = try ["new é.txt", "gone", "crlf", "staged"].map { try review.undo(parts[$0]!.id) }
    #expect(repo.read("new é.txt") == nil)
    #expect(repo.read("gone") == "bye\n")
    #expect(repo.read("crlf") == "a\r\nb\r\n")
    #expect(repo.read("staged") == "1\n")
    for patch in patches { try review.takeBack(patch) }
    #expect(repo.read("new é.txt") == "no newline at the end")
    #expect(repo.read("gone") == nil)
    #expect(repo.read("crlf") == "a\r\nc\r\n")
    #expect(repo.read("staged") == "2\n")
}

@Test func reviewWorksBeforeTheFirstCommit() throws {
    let repo = try Repo()
    try repo.write("a", "1\n")
    #expect(try repo.review.hunks()?.map(\.title) == ["new file"])
}

@Test func reviewNeedsARepo() {
    #expect(Review.url(for: "/") == nil)
    #expect(Review(URL(string: "https://example.com/")!) == nil)
}

@Test func reviewCommandTakesTheFolder() throws {
    #expect(try CLI.parse(["review", "--cwd", "/tmp"], pane: 1).args["cwd"] == "/tmp")
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["review", "now"], pane: 1) }
}

@MainActor @Test func reviewPageKeepsUndoesAndTakesBack() async throws {
    let repo = try Repo(commit: ["a": "1\n", "b": "1\n"])
    try repo.write("a", "</script>\n")
    try repo.write("b", "2\n")
    let browser = BrowserView(url: Review.url(for: repo.path))
    func state() async throws -> String {
        try await browser.webView.callAsyncJavaScript("""
            return [...document.querySelectorAll('.part')].map(p => p.querySelector('.file').textContent + ':' + p.querySelector('.state').textContent).join(' ')
            """, contentWorld: .page) as? String ?? ""
    }
    func press(_ key: String) async throws {
        _ = try await browser.webView.callAsyncJavaScript("dispatchEvent(new KeyboardEvent('keydown', { key }))", arguments: ["key": key], contentWorld: .page)
    }
    func wait(for wanted: String) async throws {
        for _ in 0..<60 where try await state() != wanted { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try await state() == wanted)
    }
    try await wait(for: "a: b:")
    #expect(browser.url?.scheme == Review.scheme)
    try await press("y")
    try await wait(for: "a:✓ kept b:")
    try await press("x")
    try await wait(for: "a:✓ kept b:undone")
    #expect(repo.read("b") == "1\n")
    try await press("u")
    try await wait(for: "a:✓ kept b:")
    #expect(repo.read("b") == "2\n")
    let forged = try await browser.webView.callAsyncJavaScript(
        "return await webkit.messageHandlers.salttySave.postMessage({ token: 'guess', do: 'undo' })", contentWorld: .page) as? String
    #expect(forged == #"{"error":"not allowed"}"#)
}

private let block = "s {\n  a\n  b\n  c\n  one\n  d\n  e\n  f\n}\n"
private let changed = block.replacingOccurrences(of: "one", with: "two")

@Test func reviewUndoesTheRightOneOfTwinBlocks() throws {
    let repo = try Repo(commit: ["f": "top\n" + changed + block])
    let added = (1...10).map { "new \($0)\n" }.joined()
    try repo.write("f", "top\n" + added + changed + changed)
    let review = try repo.review
    let patch = try review.undo(try #require(review.hunks()?.last?.id))
    #expect(repo.read("f") == "top\n" + added + changed + block)
    try review.takeBack(patch)
    #expect(repo.read("f") == "top\n" + added + changed + changed)
}

@Test func reviewTakesBackIntoTheRightOneOfTwinBlocks() throws {
    let repo = try Repo(commit: ["f": "top\n" + block + block])
    let added = (1...9).map { "new \($0)\n" }.joined()
    try repo.write("f", "top\n" + added + block + changed)
    let review = try repo.review
    let second = try review.undo(try #require(review.hunks()?.last?.id))
    let first = try review.undo(try #require(review.hunks()?.first?.id))
    #expect(repo.read("f") == "top\n" + block + block)
    try review.takeBack(second)
    #expect(repo.read("f") == "top\n" + block + changed)
    try review.takeBack(first)
    #expect(repo.read("f") == "top\n" + added + block + changed)
}

@Test func reviewUnstagesWhatItUndoes() throws {
    let repo = try Repo(commit: ["a": "1\n"])
    try repo.write("a", "2\n")
    try repo.write("new", "x\n")
    repo.git("add", ".")
    let staged = repo.git("status", "--porcelain")
    let review = try repo.review
    let patches = try #require(review.hunks()).map { try review.undo($0.id) }
    #expect(repo.git("status", "--porcelain") == "")
    for patch in patches { try review.takeBack(patch) }
    #expect(repo.git("status", "--porcelain") == staged)

    try repo.write("a", "3\n")
    let id = try #require(review.hunks()?.first?.id)
    #expect(throws: Review.Failure.self) { try review.undo(id) }
    #expect(repo.read("a") == "3\n")
}

@Test func reviewWontUndoWhatGitStoresDifferently() throws {
    let repo = try Repo(commit: [".gitattributes": "*.nb filter=strip\n"])
    repo.git("config", "filter.strip.clean", "grep -v OUTPUT")
    try repo.write("new.nb", "x\nOUTPUT precious\n")
    let review = try repo.review
    let id = try #require(review.hunks()?.first?.id)
    #expect(throws: Review.Failure.self) { try review.undo(id) }
    #expect(repo.read("new.nb") == "x\nOUTPUT precious\n")
}

@Test func reviewForgetsWhichTwinWasKept() throws {
    let repo = try Repo(commit: ["f": block + block])
    try repo.write("f", changed + changed)
    let review = try repo.review
    let ids = try #require(review.hunks()).map(\.id)
    #expect(Set(ids).count == 2)
    _ = try review.undo(ids[0])
    #expect(try #require(review.hunks()).allSatisfy { !ids.contains($0.id) })
}

@Test(.timeLimit(.minutes(1))) func gitCanPrintManyWarnings() throws {
    let repo = try Repo()
    repo.git("config", "alias.noise", "!yes warning | head -c 300000 >&2; echo ok")
    #expect(repo.git("noise") == "ok\n")
}

@MainActor @Test func reviewErrorsStayUntilTheNextKey() async throws {
    let repo = try Repo(commit: ["a": "1\n"])
    try repo.write("empty", "")
    let browser = BrowserView(url: Review.url(for: repo.path))
    let js = { (code: String) in try await browser.webView.callAsyncJavaScript(code, contentWorld: .page) as? String ?? "" }
    for _ in 0..<60 where try await js("return document.querySelector('.file')?.textContent") != "empty" { try await Task.sleep(for: .milliseconds(50)) }
    _ = try await js("dispatchEvent(new KeyboardEvent('keydown', { key: 'x' }))")
    let message = "return document.getElementById('message').textContent"
    for _ in 0..<60 where try await js(message).isEmpty { try await Task.sleep(for: .milliseconds(50)) }
    _ = try await js("last = ''; await refresh()")
    #expect(try await js(message).contains("can't be undone"))
}
