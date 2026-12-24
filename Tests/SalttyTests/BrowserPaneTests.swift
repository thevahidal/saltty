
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

@MainActor private func eval(_ page: BrowserView, _ code: String) async throws -> String {
    "\(try await page.webView.callAsyncJavaScript(code, contentWorld: .page) ?? "nil")"
}

@Test @MainActor func failedTabsAreStillSaved() async throws {
    let dead = URL(string: "http://127.0.0.1:1/")!
    let one = try page("one")
    let pane = BrowserPane(urls: [one, dead], current: 1)
    try await settle(pane.page)
    #expect(pane.saved == .browser(url: dead.absoluteString, tabs: [one.absoluteString, dead.absoluteString], current: 1))
}

@Test @MainActor func onlyClicksOpenWindowsAndWebPagesCantOpenFiles() async throws {
    let pane = BrowserPane(url: try page("auto", "<script>window.open('about:blank')</script>"))
    try await settle(pane.page)
    try await Task.sleep(for: .milliseconds(300))
    #expect(pane.pages.count == 1)

    // A window the opener can still drive.
    #expect(try await eval(pane.page, "return window.open('') !== null") == "1")
    #expect(pane.pages.count == 2)

    let file = try page("secret")
    pane.select(0)
    pane.page.webView.loadHTMLString("web", baseURL: URL(string: "https://example.invalid/"))
    try await settle(pane.page)
    _ = try await eval(pane.page, "window.open('\(file.absoluteString)')")
    try await Task.sleep(for: .milliseconds(500))
    #expect(!pane.pages.contains { $0.url == file })
}

@Test @MainActor func backWorksAcrossPreviews() async throws {
    let one = try page("one")
    let folder = one.deletingLastPathComponent()
    let notes = folder.appending(path: UUID().uuidString + ".md"), table = folder.appending(path: UUID().uuidString + ".csv")
    try Data("# Notes".utf8).write(to: notes)
    try Data("a\n1\n".utf8).write(to: table)
    let pane = BrowserPane(url: one)
    let view = pane.page
    func settled() async throws {
        try await Task.sleep(for: .milliseconds(500))
        try await settle(view)
    }
    try await settled()
    view.load(table)
    try await settled()
    view.load(notes)
    try await settled()
    view.reloadOrStop()
    try await settled()
    #expect(view.webView.backForwardList.backList.map(\.url.lastPathComponent) == [one.lastPathComponent, table.lastPathComponent])

    // The file changed while away: back shows it as it is now, and it can still be saved.
    try Data("a\n2\n".utf8).write(to: table)
    view.webView.goBack()
    try await settled()
    #expect(try await eval(view, "return document.querySelector('tbody td').textContent") == "2")
    _ = try await eval(view, """
        const td = document.querySelector('tbody td');
        td.textContent = '3';
        td.dispatchEvent(new Event('input'));
        document.getElementById('save').click();
        """)
    try await settled()
    #expect(try String(contentsOf: table, encoding: .utf8) == "a\n3\n")
    #expect(view.webView.canGoForward)
    view.webView.goBack()
    try await settled()
    #expect(view.url?.lastPathComponent == one.lastPathComponent)
}

@MainActor @Test func paintToolsFloatOverThePageAndClose() throws {
    let pane = BrowserPane(url: URL(string: "about:blank")!)
    pane.page.layoutSubtreeIfNeeded()
    let bar = try #require(pane.page.subviews.compactMap { $0 as? AnnotateBar }.first)
    #expect(pane.page.webView.frame == pane.page.bounds)
    #expect(!bar.isHidden && pane.page.bounds.contains(bar.frame))
    pane.showsTools = false
    #expect(bar.isHidden)
    // A tab opened while they're closed has them closed too.
    let other = pane.open(URL(string: "about:blank")!)
    #expect(other.subviews.compactMap { $0 as? AnnotateBar }.first?.isHidden == true)
    pane.showsTools = true
    #expect(!bar.isHidden)
}

@MainActor @Test func showAddsTabReusesSameURLAndFillsBlank() throws {
    let one = try page("one"), two = try page("two")
    let pane = BrowserPane(url: URL(string: "about:blank")!)
    pane.show(one)
    #expect(pane.pages.count == 1 && pane.page.url?.lastPathComponent == one.lastPathComponent)
    pane.show(two)
    #expect(pane.pages.count == 2 && pane.current == 1)
    pane.show(one)
    #expect(pane.pages.count == 2 && pane.current == 0)
    let three = try page("three")
    pane.show(three, replace: true)
    #expect(pane.pages.count == 2 && pane.current == 0 && pane.page.url?.lastPathComponent == three.lastPathComponent)
    pane.show(two, replace: true)
    #expect(pane.pages.count == 2 && pane.current == 0 && pane.page.url?.lastPathComponent == two.lastPathComponent)
}

@Test @MainActor func closingAStuckPageEndsItsProcess() async throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let pane = BrowserPane(url: try page("stuck"))
    window.contentView!.addSubview(pane)
    try await settle(pane.page)
    let pid = try #require(pane.page.webView.value(forKey: "_webProcessIdentifier") as? pid_t)
    // The unanswered command keeps the page object alive, as `saltty browser eval` would.
    pane.page.perform(["action": "eval", "code": "(() => { for (;;) {} })()"]) { _ in }
    try await Task.sleep(for: .milliseconds(500))
    pane.removeFromSuperview()
    for _ in 0..<100 where kill(pid, 0) == 0 { try await Task.sleep(for: .milliseconds(100)) }
    #expect(kill(pid, 0) != 0)
}

@MainActor @Test func eachOwnerReusesItsTab() throws {
    let user = try page("user"), one = try page("one"), two = try page("two"), other = try page("other")
    let pane = BrowserPane(url: user)
    pane.show(one, owner: 7)
    pane.show(two, owner: 7)
    #expect(pane.pages.count == 2 && pane.page.url?.lastPathComponent == two.lastPathComponent)
    pane.show(other, owner: 8)
    #expect(pane.pages.count == 3)
    pane.select(0)
    pane.show(one, owner: 7)
    #expect(pane.pages.count == 3 && pane.current == 1)
    #expect(pane.pages[0].url?.lastPathComponent == user.lastPathComponent)
    pane.show(try page("extra"), owner: 7, new: true)
    #expect(pane.pages.count == 4 && pane.tab(of: 7) == 3)
}

@MainActor @Test func ownersLeaveOtherTabsTheirs() throws {
    let pane = BrowserPane(url: URL(string: "about:blank")!)
    pane.show(try page("one"), owner: 7)
    #expect(pane.pages.count == 2 && pane.pages[0].url?.absoluteString == "about:blank")
    pane.select(0)
    pane.show(try page("two"), replace: true, owner: 7)
    #expect(pane.pages[0].owner == nil && pane.pages.count == 2)
}

@Test func profileFollowsTheClaudeConfigFolder() {
    var settings = Settings()
    settings.browserProfile = "personal"
    settings.profiles = [("work", "/Users/x/.claude-work")]
    #expect(settings.profile(forClaudeDir: "/Users/x/.claude-work/") == "work")
    #expect(settings.profile(forClaudeDir: "/Users/x/.claude") == "personal")
    #expect(settings.profile(forClaudeDir: nil) == "personal")
}

@Test @MainActor func profilesKeepTheirOwnLogins() {
    let work = BrowserPane(url: URL(string: "about:blank")!, profile: "work")
    let personal = BrowserPane(url: URL(string: "about:blank")!, profile: "personal")
    let shared = BrowserPane(url: URL(string: "about:blank")!)
    #expect(work.page.webView.configuration.websiteDataStore !== personal.page.webView.configuration.websiteDataStore)
    #expect(work.page.webView.configuration.websiteDataStore !== shared.page.webView.configuration.websiteDataStore)
    #expect(work.page.webView.configuration.websiteDataStore.identifier == Profile.store("work").identifier)
}

@Test @MainActor func sidewaysKeysWalkTabsThenLeave() {
    let blank = URL(string: "about:blank")!
    let pane = BrowserPane(urls: [blank, URL(string: "about:blank#2")!, URL(string: "about:blank#3")!], current: 1)
    #expect(pane.step(.right) && pane.current == 2)
    #expect(!pane.step(.right) && pane.current == 2)
    #expect(pane.step(.left) && pane.step(.left) && pane.current == 0)
    #expect(!pane.step(.left))
    #expect(!pane.step(.down) && !pane.step(.up))
}

// Not a text field: those pull in the input method, which can crash the test host.
private final class FocusSink: NSView {
    override var acceptsFirstResponder: Bool { true }
}

@Test @MainActor func fillingAFieldLeavesFocusWhereItWas() async throws {
    let window = SalttyWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
    let field = FocusSink(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
    let pane = BrowserPane(url: try page("form", "<input id=a autofocus>"))
    pane.frame = NSRect(x: 0, y: 40, width: 900, height: 500)
    window.contentView?.addSubview(field)
    window.contentView?.addSubview(pane)
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(field)
    try await settle(pane.page)
    let response = await run(pane, ["action": "fill", "target": "#a", "text": "hi"])
    try await Task.sleep(for: .milliseconds(500))
    #expect(response.ok)
    #expect(window.firstResponder === field)
    #expect(await run(pane, ["action": "click", "target": "#a"]).ok)
    #expect(window.firstResponder === field)
    pane.page.webView.takeFocus()
    #expect(window.firstResponder === pane.page.webView)
}

@Test func addressBarSearchesForWhatIsNotAnAddress() {
    let engine = "https://duck.test/?q=%s"
    #expect(address(from: "example.com/a", search: engine)?.absoluteString == "https://example.com/a")
    #expect(address(from: "localhost:3000", search: engine)?.absoluteString == "http://localhost:3000")
    #expect(address(from: "http://x.test", search: engine)?.absoluteString == "http://x.test")
    #expect(address(from: "asdfgh", search: engine)?.absoluteString == "https://duck.test/?q=asdfgh")
    #expect(address(from: "a b&c", search: engine)?.absoluteString == "https://duck.test/?q=a%20b%26c")
    #expect(address(from: "asdfgh", search: nil) == nil)
    #expect(address(from: "  ", search: engine) == nil)
}

@Test @MainActor func failedLoadKeepsItsAddressAndSaysWhy() async throws {
    let dead = URL(string: "http://127.0.0.1:59999/x")!
    let pane = BrowserPane(url: dead)
    for _ in 0..<50 where pane.page.webView.title != "Can't open page" { try await Task.sleep(for: .milliseconds(100)) }
    #expect(pane.page.url == dead)
    #expect(pane.page.webView.title == "Can't open page")
    #expect(pane.page.webView.isLoading == false)
}

@Test @MainActor func tabsReorderAndMoveBetweenPanes() {
    let blank = URL(string: "about:blank")!
    let pane = BrowserPane(urls: [blank, blank, blank], current: 1)
    let (a, b, c) = (pane.pages[0], pane.pages[1], pane.pages[2])
    pane.move(0, to: 2)
    #expect(pane.pages == [b, c, a] && pane.page === b)
    let other = BrowserPane(url: blank)
    #expect(other.detach(0) == nil)
    #expect(pane.detach(0) === b && pane.pages == [c, a])
    other.attach(b)
    #expect(other.pages.count == 2 && other.page === b && b.superview === other)
    let alone = BrowserPane(page: pane.detach(0)!, profile: nil)
    #expect(alone.pages == [c] && pane.pages == [a])
}
