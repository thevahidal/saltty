import Foundation
import Testing
import WebKit
@testable import Saltty

@Test func csvRoundTrips() {
    let text = "\u{FEFF}name,note\r\nana,\"a, \"\"b\"\"\r\nc\"\r\nbo,\r\n"
    let csv = CSV(text, delimiter: ",")
    #expect(csv.rows == [["name", "note"], ["ana", "a, \"b\"\r\nc"], ["bo", ""]])
    #expect(csv.text == text)
    #expect(CSV("a\tb\nc", delimiter: "\t").text == "a\tb\nc")
    #expect(CSV("", delimiter: ",").rows.isEmpty)
}

@Test func markdownRendersAndEscapes() {
    let html = Markdown.html("# Hi\n\n- **a** [b](https://c.org)\n\n<script>x()</script>\n\n|h|\n|-|\n|v|", folder: URL(filePath: "/tmp"))
    #expect(html.contains("<h1>Hi</h1>"))
    #expect(html.contains("<ul><li><p><strong>a</strong> <a href=\"https://c.org\">b</a></p></li></ul>"))
    #expect(!html.contains("<script>"))
    #expect(html.contains("<table><tr><td>h</td></tr><tr><td>v</td></tr></table>"))
}

private func temporary(_ name: String, _ text: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: name)
    try Data(text.utf8).write(to: file)
    return file
}

@Test func previewSaveRefusesAChangedFile() throws {
    let file = try temporary("a.csv", "a\n1\n")
    var preview = try #require(Preview(file))
    try preview.save([["a"], ["2"]], force: false)
    #expect(try String(contentsOf: file, encoding: .utf8) == "a\n2\n")
    try Data("other\n".utf8).write(to: file)
    #expect(throws: Preview.SaveError.self) { try preview.save([["a"], ["3"]], force: false) }
    try preview.save([["a"], ["3"]], force: true)
    #expect(try String(contentsOf: file, encoding: .utf8) == "a\n3\n")
}

@MainActor private func settle(_ browser: BrowserView) async throws {
    for _ in 0..<100 {
        try await Task.sleep(for: .milliseconds(100))
        if !browser.webView.isLoading { return }
    }
}

@MainActor private func eval(_ browser: BrowserView, _ code: String) async throws -> String {
    let value = try await browser.webView.callAsyncJavaScript(code, contentWorld: .page)
    return value.map { "\($0)" } ?? ""
}

// The whole path in a real web view: render, edit, save, follow a link.
@Test @MainActor func previewPanesEditCsvAndRenderMarkdown() async throws {
    let file = try temporary("a.csv", "name,n\nana,10\nbo,9\n</script>,1\n")
    let browser = BrowserView(url: file)
    try await settle(browser)
    #expect(browser.url?.lastPathComponent == "a.csv")
    #expect(try await eval(browser, "return document.querySelectorAll('tbody tr').length") == "3")
    _ = try await eval(browser, """
        const td = document.querySelector('tbody td');
        td.textContent = 'zed';
        td.dispatchEvent(new Event('input'));
        document.getElementById('save').click();
        """)
    try await Task.sleep(for: .milliseconds(300))
    #expect(try String(contentsOf: file, encoding: .utf8) == "name,n\nzed,10\nbo,9\n</script>,1\n")
    #expect(try await eval(browser, "return document.getElementById('status').textContent") == "saved")
    let forged = try await eval(browser, """
        return await webkit.messageHandlers.salttySave.postMessage({ token: 'guess', rows: [], force: true }).catch(e => e.message)
        """)
    #expect(forged == "not allowed")

    let notes = file.deletingLastPathComponent().appending(path: "b.md")
    try Data("# Title\n\n[table](a.csv)".utf8).write(to: notes)
    browser.load(notes)
    try await settle(browser)
    #expect(try await eval(browser, "return document.querySelector('h1').textContent") == "Title")
    _ = try await eval(browser, "document.querySelector('a').click()")
    try await Task.sleep(for: .milliseconds(500))
    try await settle(browser)
    #expect(try await eval(browser, "return document.querySelectorAll('tbody tr').length") == "3")

}

@MainActor @Test func previewsLightUpWhatChangesOnDisk() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "saltty-live-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "a.csv"), notes = folder.appending(path: "b.md")
    func check(_ browser: BrowserView, _ wanted: String) async throws {
        let marked = "return [...document.querySelectorAll('.fresh')].map(e => e.textContent).join()"
        var got = ""
        for _ in 0..<60 {
            got = try await eval(browser, marked)
            if got == wanted { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(got == wanted)
    }
    try Data("n,v\na,1\nb,2\n".utf8).write(to: file)
    let browser = BrowserView(url: file)
    try await settle(browser)
    try Data("n,v\na,1\nb,3\n".utf8).write(to: file)
    try await check(browser, "3")
    // A row put in the middle, then a column.
    try Data("n,v\nz,9\na,1\nb,3\n".utf8).write(to: file)
    try await check(browser, "z,9")
    try Data("n,w,v\nz,x,9\na,y,1\nb,q,3\n".utf8).write(to: file)
    try await check(browser, "w,x,y,q")
    // Unsaved edits win.
    _ = try await eval(browser, "const td = document.querySelector('td'); td.textContent = 'mine'; td.dispatchEvent(new Event('input')); return ''")
    try Data("n\nother\n".utf8).write(to: file)
    try await Task.sleep(for: .milliseconds(900))
    #expect(try await eval(browser, "return document.querySelector('td').textContent") == "mine")

    try Data("# T\n\none\n\n- a\n- b\n".utf8).write(to: notes)
    let page = BrowserView(url: notes)
    try await settle(page)
    try Data("# T\n\ntwo\n\n- a\n- c\n".utf8).write(to: notes)
    try await check(page, "two,c")
}
