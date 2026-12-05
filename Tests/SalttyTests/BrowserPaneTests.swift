
import AppKit
import Testing
import WebKit
@testable import Saltty

@MainActor private func run(_ pane: BrowserPane, _ args: [String: String]) async -> Response {
    await withCheckedContinuation { done in pane.perform(args) { done.resume(returning: $0) } }
}

@MainActor private func settle(_ page: BrowserView) async throws {
    for _ in 0..<100 {
        try await Task.sleep(for: .milliseconds(100))
        if !page.webView.isLoading { return }
    }
}

private func page(_ title: String, _ body: String = "") throws -> URL {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".html")
    try Data("<title>\(title)</title>\(body)".utf8).write(to: file)
    return file
}

@Test @MainActor func browserTabsOpenSwitchGoBackAndClose() async throws {
    let one = try page("one"), two = try page("two")
    let pane = BrowserPane(url: one)
    try await settle(pane.page)
    pane.open(two)
    try await settle(pane.page)
    #expect(pane.pages.count == 2 && pane.current == 1)
    #expect(await run(pane, ["action": "tabs"]).text?.contains("2 * \"two\"") == true)

    _ = await run(pane, ["action": "switch", "tab": "1"])
    #expect(pane.current == 0 && pane.pages[1].isHidden && !pane.page.isHidden)
    #expect(await run(pane, ["action": "switch", "tab": "9"]).ok == false)

    // History belongs to the tab.
    #expect(await run(pane, ["action": "back"]).ok == false)
    pane.page.load(two)
    try await settle(pane.page)
    #expect(await run(pane, ["action": "back"]).text?.hasSuffix(one.lastPathComponent) == true)

    // A link for a new window.
    let link = try page("link", "<a target=_blank href='about:blank'>new</a>")
    pane.page.load(link)
    try await settle(pane.page)
    _ = await run(pane, ["action": "click", "target": "a"])
    try await Task.sleep(for: .milliseconds(500))
    #expect(pane.pages.count == 3 && pane.current == 2)

    _ = await run(pane, ["action": "close", "tab": "1"])
    #expect(pane.pages.count == 2 && pane.current == 1)
    _ = await run(pane, ["action": "close"])
    #expect(pane.pages.count == 1 && pane.current == 0)
}
