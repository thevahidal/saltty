import AppKit
import Testing
import WebKit
@testable import Saltty

@MainActor private func show(_ body: String) async throws -> (BrowserPane, NSWindow) {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".html")
    try Data("<title>t</title>\(body)".utf8).write(to: file)
    let pane = BrowserPane(url: file)
    let window = NSWindow(contentRect: pane.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView?.addSubview(pane)
    try await until { !pane.page.webView.isLoading }
    return (pane, window)
}

@MainActor private func until(_ done: () async throws -> Bool) async throws {
    for _ in 0..<50 {
        try await Task.sleep(for: .milliseconds(100))
        if try await done() { return }
    }
    Issue.record("timed out")
}

@MainActor private func run(_ pane: BrowserPane, _ args: [String: String]) async -> Response {
    await withCheckedContinuation { done in pane.perform(args) { done.resume(returning: $0) } }
}

@MainActor private func js(_ pane: BrowserPane, _ code: String) async throws -> String {
    "\(try await pane.page.webView.callAsyncJavaScript(code, contentWorld: .page) ?? "nil")"
}

@MainActor private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
    view.subviews.flatMap { ($0 as? T).map { [$0] } ?? views(type, in: $0) }
}

@Test @MainActor func findCountsMatchesAsYouTypeAndSteps() async throws {
    let (pane, _) = try await show("<p>salt</p><p><b>sal</b>ty\n water</p><p hidden>salt</p><p>Salt</p>")
    pane.run(.find)
    let bar = try #require(views(FindBar.self, in: pane).first)
    let field = try #require(views(NSTextField.self, in: bar).first { $0.isEditable })
    #expect(!bar.isHidden)
    func current() async throws -> String {
        "\(try await pane.page.webView.callAsyncJavaScript("return salttyFind.current()", contentWorld: BrowserView.keysWorld) ?? "nil")"
    }
    func type(_ text: String) { field.stringValue = text; bar.onFind(text) }
    type("sal")
    try await until { bar.place.stringValue == "1 of 3" }
    // The longer word stays on the first match.
    type("salt")
    try await until { bar.place.stringValue == "1 of 3" }
    bar.onReturn(true)
    try await until { bar.place.stringValue == "3 of 3" }
    // Across elements and line breaks, but not from one block into the next.
    type("salty water")
    try await until { try await current() == "salty\n water" }
    type("water salt")
    try await until { bar.place.stringValue == "no matches" }
    // A capital letter makes case count.
    type("Salt")
    try await until { bar.place.stringValue == "1 of 1" }
    bar.onClose()
    #expect(bar.isHidden)
    try await until { try await current() == "nil" }
}

@Test @MainActor func zoomStepsAndResets() async throws {
    let (pane, _) = try await show("<p>x</p>")
    pane.run(.zoom(1))
    pane.run(.zoom(1))
    #expect(pane.page.webView.pageZoom == 1.25)
    pane.run(.zoom(-1))
    #expect(pane.page.webView.pageZoom == 1.15)
    pane.run(.zoom(0))
    #expect(pane.page.webView.pageZoom == 1)
    for _ in 0..<20 { pane.run(.zoom(1)) }
    #expect(pane.page.webView.pageZoom == 3)
}

@Test @MainActor func dialogsAreDismissedForAgentsAndLogged() async throws {
    let (pane, window) = try await show("<button onclick=\"document.title = confirm('sure?')\">go</button><input type=file>")
    #expect(await run(pane, ["action": "click", "target": "button"]).ok)
    #expect(try await js(pane, "return document.title") == "false")
    #expect(await run(pane, ["action": "click", "target": "input"]).ok)
    let log = await run(pane, ["action": "console"]).text ?? ""
    #expect(log.contains("confirm dismissed: sure?") && log.contains("file picker dismissed"))
    #expect(window.attachedSheet == nil)
}

@Test @MainActor func usersAnswerDialogsAndClosingThePageAnswersThem() async throws {
    let (pane, window) = try await show("")
    window.orderFront(nil)
    defer { window.orderOut(nil) }
    _ = try await js(pane, "setTimeout(() => { document.title = confirm('sure?') }, 10)")
    try await until { window.attachedSheet != nil }
    // An agent isn't left waiting on it.
    #expect(await run(pane, ["action": "eval", "code": "1"]).error?.contains("dialog") == true)
    window.endSheet(try #require(window.attachedSheet), returnCode: .alertFirstButtonReturn)
    try await until { try await js(pane, "return document.title") == "true" }

    _ = try await js(pane, "setTimeout(() => { document.title = confirm('again?') }, 10)")
    try await until { window.attachedSheet != nil }
    pane.removeFromSuperview()
    try await until { window.attachedSheet == nil }
    try await until { try await js(pane, "return document.title") == "false" }
}

@Test @MainActor func tabsOpenBehindTheCurrentOne() async throws {
    let (pane, _) = try await show("one")
    let shown = pane.page
    let new = pane.open(URL(string: "about:blank")!, behind: true)
    #expect(pane.page === shown && pane.pages[1] === new && new.isHidden)
}

@Test @MainActor func addressBarGivesThePageFocusAndHidesSuggestionsOnATabChange() async throws {
    let (pane, window) = try await show("one")
    let header = PaneHeaderView(pane: pane)
    header.frame = NSRect(x: 0, y: 0, width: 600, height: 50)
    window.contentView?.addSubview(header)
    header.update(index: 1, focused: true)
    History.of(nil).add(URL(string: "https://suggested.example/")!, title: "")
    let list = { views(SuggestionList.self, in: window.contentView!).first }

    pane.run(.address)
    let editor = try #require(window.firstResponder as? NSTextView)
    editor.insertText("suggested", replacementRange: editor.selectedRange())
    #expect(list()?.isHidden == false)
    pane.open(URL(string: "about:blank")!)
    header.update(index: 1, focused: true)
    #expect(list()?.isHidden == true)
    #expect(window.firstResponder === pane.page.webView)

    pane.run(.address)
    (window.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    #expect(window.firstResponder === pane.page.webView)
}

@Test @MainActor func aCommandThatNeverEndsDoesntBlockDialogsForGood() async throws {
    let (pane, window) = try await show("")
    window.orderFront(nil)
    defer { window.orderOut(nil) }
    _ = pane.page.beginCommand(limit: 0.5)
    _ = try await js(pane, "document.title = confirm('first?')")
    #expect(try await js(pane, "return document.title") == "false")
    try await Task.sleep(for: .seconds(0.7))
    _ = try await js(pane, "setTimeout(() => { document.title = confirm('sure?') }, 10)")
    try await until { window.attachedSheet != nil }
    window.endSheet(try #require(window.attachedSheet), returnCode: .alertFirstButtonReturn)
    try await until { try await js(pane, "return document.title") == "true" }
}

@Test @MainActor func headerToolsTakeClicksOnlyUnderThePointer() async throws {
    let (pane, window) = try await show("one")
    let header = PaneHeaderView(pane: pane)
    header.frame = NSRect(x: 0, y: 0, width: 600, height: 56)
    window.contentView?.addSubview(header)
    header.layoutSubtreeIfNeeded()
    let close = NSPoint(x: 583, y: header.isFlipped ? 41 : 15)
    let hit = { header.hitTest(window.contentView!.convert(close, from: header)) }
    #expect(hit() === header)
    let move = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
    header.mouseEntered(with: move)
    #expect((hit() as? NSButton)?.toolTip == "Close pane")
}
