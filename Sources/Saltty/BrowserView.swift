import AppKit
import WebKit

// One tab of a BrowserPane. The pane's header has the tabs, address bar and navigation.
// Agents drive it with `saltty browser …` (see `perform`).
final class BrowserView: NSView, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private var tabs: BrowserPane? { superview as? BrowserPane }
    private var paneID: Int { tabs?.id ?? 0 }
    let webView: FocusWebView
    // The terminal pane whose `browser open` this tab is for; that pane's next one loads here.
    var owner: Int?
    private var observers: [NSKeyValueObservation] = []
    // Console output and page errors since the last `saltty browser console`.
    private var consoleLines: [String] = []
    // fetch and XHR requests since the last `saltty browser network`.
    private var networkLines: [String] = []
    private let markup = MarkupView()
    private(set) lazy var bar = AnnotateBar(markup: markup)
    private var picked: [String: Any]?
    // The page the marks belong to.
    private var markedPage: String?
    // The CSV or Markdown file on screen, and the one being loaded.
    private var preview: Preview? { didSet { watch() } }
    private var watching = false
    private var rendering: URL?
    // The repo under review, when that's the page.
    // The paint toolbar would cover its keys.
    private var review: Review? { didSet { bar.isHidden = review != nil || tabs?.showsTools == false } }
    // A preview reached by back or forward, to render afresh.
    private var stale: Preview?
    // What was asked for; WebKit has no address after a load that failed.
    private var requested: URL?
    // The address whose load failed, while the error page shows.
    private var failedURL: URL?
    static let keysWorld = WKContentWorld.world(name: "saltty-keys")
    private let vimKeys = Settings.load().browserVimKeys
    private let findBar = FindBar()
    private let agentCursor = AgentCursor()
    private let notice = DownloadNotice()
    private var downloads: [WKDownload: URL] = [:]
    // Agent commands still running; nobody may be there to answer a dialog they open.
    private var commands: Set<UUID> = []
    private var dialog: NSWindow?
    // Dialogs this page has shown, and whether the user has had enough of them.
    private var dialogs = 0
    private var muted = false

    // `url` is nil for a window a page opened; WebKit then loads it, with `config` linking the two.
    init(url: URL?, profile: String? = nil, configuration config: WKWebViewConfiguration = WKWebViewConfiguration()) {
        // A window a page opened keeps the store of the page that opened it.
        if url != nil { config.websiteDataStore = Profile.store(profile) }
        // Its own, so each tab's console and saves come to it.
        config.userContentController = WKUserContentController()
        // Only a click or a command opens windows, not a script on its own.
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        for source in [BrowserScripts.console, BrowserScripts.input, BrowserScripts.network, BrowserScripts.scrolled] {
            config.userContentController.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        // In a world of its own, so the page can't see or change it.
        for source in [BrowserScripts.findText] + (vimKeys ? [BrowserScripts.vimKeys] : []) {
            config.userContentController.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.keysWorld))
        }
        // Tab reaches links too, not only fields.
        config.preferences.tabFocusesLinks = true
        // Without a Safari version token, Google sites call this an unsupported browser.
        config.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        // Adds Inspect Element to the page's menu.
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        webView = FocusWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 600), configuration: config)
        super.init(frame: webView.frame)
        // Not set in `layout`: a docked inspector takes part of the page's space.
        webView.autoresizingMask = [.width, .height]
        config.userContentController.add(ConsoleHandler(self), name: "saltty")
        config.userContentController.add(FindHandler(self), contentWorld: Self.keysWorld, name: "salttyFind")
        config.userContentController.addScriptMessageHandler(SaveHandler(self), contentWorld: .page, name: "salttySave")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        wantsLayer = true
        layer?.backgroundColor = Theme.window.cgColor
        addSubview(webView)
        addSubview(markup)
        addSubview(agentCursor)
        addSubview(bar)
        addSubview(notice)
        addSubview(findBar)
        findBar.onFind = { [weak self] in self?.find($0) }
        findBar.onReturn = { [weak self] in self?.returnInFind(backwards: $0) }
        findBar.onClose = { [weak self] in self?.closeFind() }
        bar.shadow = NSShadow()
        bar.layer?.shadowColor = NSColor.black.cgColor
        bar.layer?.shadowOpacity = 0.5
        bar.layer?.shadowRadius = 12
        bar.layer?.shadowOffset = NSSize(width: 0, height: -4)
        markup.page = webView
        markup.bar = bar
        markup.onChange = { [weak self] in self?.bar.refresh() }
        markup.onEscape = { [weak self] in self?.resetAnnotate() }
        bar.onTool = { [weak self] tool in self?.use(tool) }
        bar.onSend = { [weak self] in self?.addToChat() }
        bar.onClose = { [weak self] in self?.tabs?.showsTools = false }
        webView.onEscape = { [weak self] in
            guard let self else { return false }
            if self.markup.tool != nil || self.markup.canClear || self.picked != nil {
                self.resetAnnotate()
            } else if !self.findBar.isHidden {
                self.closeFind()
            } else {
                return false
            }
            return true
        }
        // Title and address show in the pane header and are saved with the tab.
        observers = [
            webView.observe(\.title) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if !self.webView.isLoading, self.failedURL == nil, let url = self.webView.url { History.of(self.tabs?.profile).rename(url, to: self.webView.title ?? "") }
                    self.changed()
                }
            },
            webView.observe(\.url) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    self?.leftPage()
                    self?.changed()
                }
            },
            webView.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } },
            webView.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } },
            webView.observe(\.isLoading) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } },
            webView.observe(\.estimatedProgress) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } },
        ]
        if let url { load(url) }
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Next turn, as a pane being moved is back in a window by then.
        if window == nil { DispatchQueue.main.async { [self] in if window == nil { endIfStuck() } } }
    }

    // WebKit can't close a page stuck in a script, and its process would spin forever.
    private func endIfStuck() {
        var silent: WKWebView? = webView
        silent?.evaluateJavaScript("0") { _, _ in silent = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated {
                _ = silent?.perform(NSSelectorFromString("_killWebContentProcessAndResetState"))
            }
        }
    }

    // Local files may also read their folder, so a built site's CSS and scripts load.
    func load(_ url: URL) {
        requested = url
        preview = Preview(url)
        review = Review(url)
        if let preview {
            render(preview, newEntry: true)
        } else if let review {
            rendering = url
            webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: review.html)
        } else if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    // Shows what an agent writes to the file as it does.
    private func watch() {
        guard preview != nil, !watching else { return }
        watching = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated {
                self?.watching = false
                self?.showChanges()
                self?.watch()
            }
        }
    }

    private func showChanges() {
        guard !isHiddenOrHasHiddenAncestor, !webView.isLoading, let fresh = preview?.changedOnDisk() else { return }
        webView.callAsyncJavaScript("return window.salttyUpdate?.(content) ?? false", arguments: ["content": fresh.content], in: nil, in: .page) { [weak self] result in
            MainActor.assumeIsolated {
                // Refused while there are unsaved edits, so saving still says the file changed.
                guard let self, case .success(let shown) = result, shown as? Bool == true, self.preview?.token == fresh.token else { return }
                self.preview = fresh
            }
        }
    }

    // A simulated request adds to the history, so `back` works; an HTML string replaces what's there.
    private func render(_ preview: Preview, newEntry: Bool) {
        self.preview = preview
        rendering = preview.file
        if newEntry {
            webView.loadSimulatedRequest(URLRequest(url: preview.file), responseHTML: preview.html)
        } else {
            webView.loadHTMLString(preview.html, baseURL: preview.file)
        }
    }

    var url: URL? { webView.url ?? requested }

    // Typed into the address bar.
    func go(_ text: String) {
        if let url = address(from: text, search: Settings.load().searchEngine) { load(url) }
    }

    func reloadOrStop() {
        if webView.isLoading {
            webView.stopLoading()
        } else if let preview, let fresh = Preview(preview.file) {
            render(fresh, newEntry: false)
        } else if let failedURL {
            load(failedURL)
        } else if webView.url == nil, let requested {
            load(requested)
        } else {
            webView.reload()
        }
    }

    // Links, reload and back to a CSV or Markdown file render it again instead of showing its source.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, action.modifierFlags.contains(.command), let url = action.request.url {
            decisionHandler(.cancel)
            if mayOpen(url, from: action) { tabs?.open(url, behind: true) }
            return
        }
        guard action.targetFrame?.isMainFrame == true, let url = action.request.url else { return decisionHandler(.allow) }
        if url == rendering {
            rendering = nil
            return decisionHandler(.allow)
        }
        // Only saltty opens a review, not a page.
        if url.scheme == Review.scheme {
            decisionHandler(.cancel)
            if [.backForward, .reload].contains(action.navigationType) { load(url) }
            return
        }
        // An anchor on the same page.
        if url.fragment != nil, url.path == preview?.file.path { return decisionHandler(.allow) }
        if let next = Preview(url) {
            // WebKit has the old HTML; show that, then render the file as it is now.
            if action.navigationType == .backForward {
                preview = nil
                stale = next
                return decisionHandler(.allow)
            }
            decisionHandler(.cancel)
            return load(next.file)
        }
        preview = nil
        review = nil
        failedURL = nil
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
        let attachment = disposition?.lowercased().hasPrefix("attachment") == true
        decisionHandler(attachment || !response.canShowMIMEType ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }

    // Saved to ~/Downloads, with " 2", " 3" … before the extension if the name is taken.
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor (URL?) -> Void) {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let name = URL(filePath: suggestedFilename)
        var target = folder.appending(path: suggestedFilename)
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            let stem = name.deletingPathExtension().lastPathComponent
            target = folder.appending(path: "\(stem) \(n)").appendingPathExtension(name.pathExtension)
            n += 1
        }
        downloads[download] = target
        notice.show("Downloading \(target.lastPathComponent)…", done: false)
        completionHandler(target)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = downloads.removeValue(forKey: download) else { return }
        notice.show("Saved \(file.lastPathComponent) to Downloads", file: file, done: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let name = downloads.removeValue(forKey: download)?.lastPathComponent ?? "file"
        notice.show("Couldn't download \(name): \(error.localizedDescription)", done: true)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }

    // A failed load keeps its address and says why, where WebKit would leave a blank page with no address.
    private func failed(_ error: Error) {
        let error = error as NSError
        // Cancelled, and WebKit's own "frame load interrupted" (102) for downloads and cancelled policies.
        let interrupted = error.domain == "WebKitErrorDomain" && error.code == 102
        guard error.code != NSURLErrorCancelled, !interrupted else { return }
        guard let url = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? requested else { return }
        failedURL = url
        rendering = url
        webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: errorPage(for: url, message: error.localizedDescription))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let next = stale else {
            if failedURL == nil, let url = webView.url, url.scheme != Review.scheme { History.of(tabs?.profile).add(url, title: webView.title ?? "") }
            return
        }
        stale = nil
        render(next, newEntry: false)
    }

    // A new document, even at the same address: what was marked or picked is gone.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        resetAnnotate()
        if !findBar.isHidden { if findBar.isEditing { closeFind() } else { hideFind() } }
        (dialogs, muted) = (0, false)
        // The new page reports its own scroll only once it has loaded.
        scrolled(to: .zero)
    }

    // Single-page apps change the address without a new document.
    private func leftPage() {
        let page = url.map(pageKey)
        if page != markedPage { resetAnnotate() }
        markedPage = page
    }

    // From the CSV page's Save. Writes only the file on screen; nil means saved.
    fileprivate func save(_ message: WKScriptMessage) -> String? {
        guard let body = message.body as? [String: Any], message.frameInfo.isMainFrame,
              let token = preview?.token, body["token"] as? String == token,
              let rows = body["rows"] as? [[String]] else { return "not allowed" }
        do {
            try preview?.save(rows, force: body["force"] as? Bool ?? false)
            return nil
        } catch Preview.SaveError.changed {
            return "changed"
        } catch {
            return error.localizedDescription
        }
    }

    // From the review page. Git runs off the main thread.
    fileprivate func review(_ message: WKScriptMessage, reply: @escaping @MainActor (String) -> Void) -> Bool {
        guard let review else { return false }
        guard let body = message.body as? [String: Any], message.frameInfo.isMainFrame, body["token"] as? String == review.token else {
            reply(#"{"error":"not allowed"}"#)
            return true
        }
        let id = body["id"] as? String ?? ""
        let send = { @MainActor (fields: [String: String]) in reply(String(decoding: (try? JSONEncoder().encode(fields)) ?? Data(), as: UTF8.self)) }
        let attempt = { (work: @escaping @Sendable () throws -> [String: String]) in
            Review.queue.async {
                var fields: [String: String]
                do { fields = try work() } catch { fields = ["error": (error as? Review.Failure)?.reason ?? error.localizedDescription] }
                let result = fields
                DispatchQueue.main.async { MainActor.assumeIsolated { send(result) } }
            }
        }
        switch body["do"] as? String {
        case "list":
            Review.queue.async {
                let parts = review.hunks()
                DispatchQueue.main.async { MainActor.assumeIsolated { reply(self.listing(parts, of: review)) } }
            }
        case "undo":
            attempt { ["patch": try review.undo(id)] }
        case "takeBack":
            let patch = body["patch"] as? String ?? ""
            attempt {
                try review.takeBack(patch)
                return [:]
            }
        case "keep":
            Review.kept[review.repo, default: []].insert(id)
            send([:])
        case "unkeep":
            Review.kept[review.repo]?.remove(id)
            send([:])
        case "note":
            // Not sent: ⏎ could answer a question the agent is asking.
            (superview?.superview as? PaneContainerView)?.agentPane.paste((body["text"] as? String ?? "") + " ")
            send([:])
        default:
            send(["error": "unknown request"])
        }
        return true
    }

    private func listing(_ parts: [Review.Hunk]?, of review: Review) -> String {
        struct Listing: Encodable { let parts: [Review.Hunk]?, kept: [String], agent: String?, error: String? }
        let agent = (superview?.superview as? PaneContainerView)?.agentPane.status?.rawValue
        let listing = Listing(parts: parts, kept: Review.kept[review.repo]?.sorted() ?? [], agent: agent, error: parts == nil ? "git can't read this folder" : nil)
        return String(decoding: (try? JSONEncoder().encode(listing)) ?? Data(), as: UTF8.self)
    }

    var label: String {
        let title = webView.title ?? ""
        return title.isEmpty ? webView.url?.host() ?? "browser" : title
    }

    private func changed() { tabs?.changed() }

    // Only local pages may open local files.
    private func mayOpen(_ url: URL, from action: WKNavigationAction) -> Bool {
        url.scheme != Review.scheme && (!url.isFileURL || action.sourceFrame.securityOrigin.protocol == "file")
    }

    // A window a page opens becomes a tab.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = action.request.url, url.isFileURL {
            if mayOpen(url, from: action) { tabs?.open(url) }
            return nil
        }
        return tabs?.adopt(configuration).webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let tabs, let index = tabs.pages.firstIndex(of: self) { tabs.close(index, record: false) }
    }

    // Marks are kept in page coordinates, so they scroll with it.
    fileprivate func scrolled(to point: NSPoint) {
        markup.setBoundsOrigin(NSPoint(x: point.x * webView.pageZoom, y: point.y * webView.pageZoom))
        markup.needsDisplay = true
    }

    fileprivate func logged(_ level: String, _ text: String) {
        if level == "network" {
            networkLines.append(text)
            if networkLines.count > 500 { networkLines.removeFirst(networkLines.count - 500) }
            return
        }
        consoleLines.append("[\(level)] \(text)")
        if consoleLines.count > 500 { consoleLines.removeFirst(consoleLines.count - 500) }
    }

    // Returns the lines matching `pattern` (all if nil) and removes them; the rest stay for the next call.
    private func take(_ lines: inout [String], matching pattern: String?) throws -> [String] {
        guard let pattern else { defer { lines = [] }; return lines }
        let regex = try NSRegularExpression(pattern: pattern)
        let hit = { (line: String) in regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil }
        defer { lines = lines.filter { !hit($0) } }
        return lines.filter(hit)
    }

    // Calls back once the page stops loading, or after 15 seconds.
    func whenLoaded(waited: Double = 0, _ then: @escaping @MainActor () -> Void) {
        guard webView.isLoading, waited < 15 else { return then() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return then() }
                self.whenLoaded(waited: waited + 0.1, then)
            }
        }
    }

    // MARK: Find and zoom

    func showFind() {
        findBar.edit()
        needsLayout = true
    }

    private func closeFind() {
        hideFind()
        webView.takeFocus()
    }

    private func hideFind() {
        findBar.isHidden = true
        needsLayout = true
        inKeysWorld("salttyFind.clear()")
    }

    // Letters on the page's links; false if the page has none of saltty's keys.
    func startHints() -> Bool {
        guard vimKeys, review == nil else { return false }
        webView.takeFocus()
        inKeysWorld("salttyHints()")
        return true
    }

    private func inKeysWorld(_ code: String) { webView.evaluateJavaScript(code, in: nil, in: Self.keysWorld) }

    // From the page: `/` is 0, n is 1 and N is -1.
    fileprivate func findKey(_ step: Int) {
        guard step != 0 else { return showFind() }
        findBar.isHidden = false
        needsLayout = true
        find(findBar.text, step: step, land: true)
    }

    // With vim keys, ⏎ goes to the page, where n and N step. Without them it steps itself.
    private func returnInFind(backwards: Bool) {
        if backwards || !vimKeys || review != nil { return find(findBar.text, step: backwards ? -1 : 1) }
        guard !findBar.text.isEmpty else { return closeFind() }
        find(findBar.text, land: true)
    }

    private func find(_ text: String, step: Int = 0, land: Bool = false) {
        let script = "const found = salttyFind.run(text, step); if (land && found.count) salttyFind.land(); return found"
        webView.callAsyncJavaScript(script, arguments: ["text": text, "step": step, "land": land], in: nil, in: Self.keysWorld) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self, self.findBar.text == text, !self.findBar.isHidden else { return }
                let found = (try? result.get()) as? [String: Any]
                let count = found?["count"] as? Int ?? 0
                self.findBar.show(index: found?["index"] as? Int ?? 0, count: count, more: found?["more"] as? Bool ?? false)
                if land, count > 0 { self.webView.takeFocus() }
            }
        }
    }

    private static let zooms: [CGFloat] = [0.5, 0.75, 0.85, 1, 1.15, 1.25, 1.5, 1.75, 2, 2.5, 3]

    func zoom(_ step: Int) {
        let index = (Self.zooms.firstIndex(of: webView.pageZoom) ?? 3) + step
        guard Self.zooms.indices.contains(index) else { return }
        // Marks don't grow with the page.
        resetAnnotate()
        webView.pageZoom = step == 0 ? 1 : Self.zooms[index]
        webView.evaluateJavaScript("[scrollX, scrollY]") { [weak self] value, _ in
            if let at = value as? [Double] { self?.scrolled(to: NSPoint(x: at[0], y: at[1])) }
        }
    }

    // MARK: Dialogs

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor () -> Void) {
        ask("alert", message, frame, cancel: false) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (Bool) -> Void) {
        ask("confirm", message, frame, then: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (String?) -> Void) {
        let field = NSTextField(string: defaultText ?? "")
        field.frame.size = NSSize(width: 230, height: 24)
        ask("prompt", prompt, frame, field: field) { completionHandler($0 ? field.stringValue : nil) }
    }

    private func ask(_ kind: String, _ message: String, _ frame: WKFrameInfo, cancel: Bool = true, field: NSTextField? = nil,
                     then: @escaping @MainActor (Bool) -> Void) {
        guard let window = windowForDialog(kind, message), !muted else { return then(false) }
        let alert = NSAlert()
        let host = frame.securityOrigin.host
        alert.messageText = host.isEmpty ? "This page says" : "\(host) says"
        alert.informativeText = String(message.prefix(1000))
        alert.addButton(withTitle: "OK")
        if cancel { alert.addButton(withTitle: "Cancel") }
        alert.accessoryView = field
        if field != nil { alert.window.initialFirstResponder = field }
        alert.showsSuppressionButton = dialogs > 0
        alert.suppressionButton?.title = "Don't let this page ask again"
        dialogs += 1
        dialog = alert.window
        alert.beginSheetModal(for: window) { [weak self] answer in
            self?.dialog = nil
            if alert.suppressionButton?.state == .on { self?.muted = true }
            then(answer == .alertFirstButtonReturn)
        }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        guard let window = windowForDialog("file picker", "") else { return completionHandler(nil) }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        dialog = panel
        panel.beginSheetModal(for: window) { [weak self] answer in
            self?.dialog = nil
            completionHandler(answer == .OK ? panel.urls : nil)
        }
    }

    // Nil, and logged, when an agent's command opened it, the page is out of sight or the window already has a dialog.
    private func windowForDialog(_ kind: String, _ message: String) -> NSWindow? {
        if commands.isEmpty, !isHiddenOrHasHiddenAncestor, let window, window.attachedSheet == nil { return window }
        logged("dialog", "\(kind) dismissed: \(message)")
        return nil
    }

    // WebKit throws if a dialog is never answered, so one can't outlive its page.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window, let dialog { dialog.sheetParent?.endSheet(dialog, returnCode: .cancel) }
        super.viewWillMove(toWindow: newWindow)
    }

    // MARK: Annotate

    private func use(_ tool: MarkupTool?) {
        pick(tool == .pick)
        // Keys, `esc` above all, belong to this pane now and not to the terminal.
        if markup.isDrawing { window?.makeFirstResponder(markup) } else { webView.takeFocus() }
        changed()
    }

    // Hiding the toolbar drops what it was doing.
    func showTools(_ shown: Bool) {
        bar.isHidden = !shown || review != nil
        if !shown { resetAnnotate() }
    }

    // Puts the tool down and drops the marks and the picked element.
    private func resetAnnotate() {
        let hadFocus = (window?.firstResponder as? NSView)?.isDescendant(of: markup) == true
        markup.tool = nil
        markup.clear()
        picked = nil
        bar.picked = nil
        webView.evaluateJavaScript("window.__salttyPick?.stop()")
        if hadFocus { webView.takeFocus() }
    }

    override func layout() {
        super.layout()
        let page = webView.frame
        markup.frame = page
        agentCursor.frame = page
        findBar.frame.origin = NSPoint(x: max(4, page.maxX - findBar.frame.width - 12), y: page.maxY - findBar.frame.height - 8)
        let width = min(notice.size.width, bounds.width - 24)
        let top = findBar.isHidden ? page.maxY : findBar.frame.minY
        notice.frame = NSRect(x: page.maxX - width - 12, y: top - notice.size.height - 8, width: width, height: notice.size.height)
        bar.maxWidth = bounds.width - 8
        let size = bar.fittingSize
        // Floats over the foot of the page.
        bar.frame = NSRect(x: max(4, (bounds.width - size.width) / 2), y: page.minY + 10, width: size.width, height: size.height)
    }

    // Waits for a click on the page, then waits for the next one while the pick tool stays on.
    private func pick(_ on: Bool) {
        guard on else { return webView.evaluateJavaScript("window.__salttyPick?.cancel()") }
        webView.callAsyncJavaScript(BrowserScripts.pick, arguments: [:], in: nil, in: .page) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self, case .success(let value) = result else { return }
                guard let element = value as? [String: Any] else { return }
                self.picked = element
                self.bar.picked = element["tag"] as? String
                if self.markup.tool == .pick { self.pick(true) }
            }
        }
    }

    // Saves the page and its marks as a PNG and pastes its path, with the picked element, into the tab's agent terminal.
    private func addToChat() {
        guard let container = superview?.superview as? PaneContainerView else { return }
        let terminal = container.mainPane
        let path = NSTemporaryDirectory() + "saltty-annotate-\(paneID)-\(Int(Date().timeIntervalSince1970)).png"
        var lines = ["Screenshot of \(url?.absoluteString ?? "the page"): \(path)"]
        if let picked {
            let component = (picked["component"] as? String).map { " in <\($0)>" } ?? ""
            lines.append("Picked element `\(picked["selector"] as? String ?? "")`\(component):")
            lines.append(picked["html"] as? String ?? "")
            lines.append("Computed styles: \(picked["styles"] as? String ?? "")")
        }
        let markup = markup
        // The screenshot shows the picked element's outline only.
        webView.evaluateJavaScript("window.__salttyPick?.unhover()")
        webView.takeSnapshot(with: nil) { image, _ in
            MainActor.assumeIsolated {
                guard let image, let png = markup.png(over: image), (try? png.write(to: URL(filePath: path))) != nil else {
                    NSSound.beep()
                    return
                }
                self.resetAnnotate()
                terminal.paste(lines.joined(separator: "\n") + " ")
                container.focus(terminal)
            }
        }
    }

    // MARK: Automation

    // Returns what to call when the command is done. A script may never finish, so it counts for `limit` seconds at most.
    func beginCommand(limit: Double = 15) -> @MainActor () -> Void {
        let id = UUID()
        commands.insert(id)
        let end: @MainActor () -> Void = { [weak self] in _ = self?.commands.remove(id) }
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { MainActor.assumeIsolated { end() } }
        return end
    }

    // `args["action"]`: url, back, forward, snapshot, click, fill, drag, hover, press, scroll, eval, screenshot, console, network.
    func perform(_ args: [String: String], reply: @escaping @Sendable (Response) -> Void) {
        let end = beginCommand()
        let reply = { @Sendable (response: Response) in
            MainActor.assumeIsolated { end() }
            reply(response)
        }
        let text = { (text: String) in reply(Response(ok: true, pane: self.paneID, text: text)) }
        let fail = { (message: String) in reply(.failure(message)) }
        switch args["action"] ?? "" {
        case "url":
            text(url?.absoluteString ?? "")
        case "back", "forward":
            let back = args["action"] == "back"
            guard back ? webView.canGoBack : webView.canGoForward else { return fail("nothing to go \(back ? "back" : "forward") to") }
            if back { webView.goBack() } else { webView.goForward() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { self.whenLoaded { text(self.url?.absoluteString ?? "") } }
            }
        case "console":
            do {
                let lines = try take(&consoleLines, matching: args["grep"])
                text(lines.isEmpty ? "(no console output)" : lines.joined(separator: "\n"))
            } catch { fail("bad --grep pattern: \(error.localizedDescription)") }
        case "network":
            do {
                let lines = try take(&networkLines, matching: args["grep"])
                text(lines.isEmpty ? "(no requests)" : lines.joined(separator: "\n"))
            } catch { fail("bad --grep pattern: \(error.localizedDescription)") }
        case "snapshot":
            run(BrowserScripts.snapshot, [:], text, fail)
        case "click":
            // A click may start loading a page; answer once it has loaded.
            point(at: [args["target"] ?? ""]) {
                self.act(BrowserScripts.click, ["target": args["target"] ?? ""], { result in
                    self.agentCursor.ripple()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        MainActor.assumeIsolated { self.whenLoaded { text(result) } }
                    }
                }, fail)
            }
        case "fill":
            point(at: [args["target"] ?? ""]) {
                self.act(BrowserScripts.fill, ["target": args["target"] ?? "", "text": args["text"] ?? ""], text, fail)
            }
        case "drag":
            point(at: [args["from"] ?? "", args["to"] ?? ""]) {
                self.act(BrowserScripts.drag, ["from": args["from"] ?? "", "to": args["to"] ?? ""], text, fail)
            }
        case "hover":
            point(at: [args["target"] ?? ""]) {
                self.act(BrowserScripts.hover, ["target": args["target"] ?? ""], text, fail)
            }
        case "press":
            agentCursor.press([args["key"] ?? ""])
            run(BrowserScripts.press, ["key": args["key"] ?? ""], text, fail)
        case "scroll":
            run(BrowserScripts.scroll, ["dx": Double(args["dx"] ?? "") ?? 0, "dy": Double(args["dy"] ?? "") ?? 0], text, fail)
        case "eval":
            // As an expression first, so `document.title` works; then as statements with their own `return`.
            let code = args["code"] ?? ""
            run("return (\n\(code)\n);", [:], text) { _ in self.run(code, [:], text, fail) }
        case "screenshot":
            screenshot(to: args["path"], text, fail)
        default:
            fail("unknown browser action \(args["action"] ?? "")")
        }
    }

    // Once the page has loaded, glides the agent's cursor to the first target, then acts while it goes on to the second.
    // Out of sight it acts at once.
    private func point(at targets: [String], _ act: @escaping @MainActor () -> Void) {
        whenLoaded {
            guard self.dialog == nil, !self.isHiddenOrHasHiddenAncestor, let view = self.window?.contentView,
                  self.convert(self.bounds, to: nil).intersects(view.convert(view.bounds, to: nil)) else { return act() }
            self.webView.callAsyncJavaScript(BrowserScripts.locate, arguments: ["targets": targets], in: nil, in: .page) { result in
                MainActor.assumeIsolated {
                    // The action itself says what's wrong with the target.
                    guard case .success(let value) = result, let places = value as? [Double], places.count >= 2 else { return act() }
                    let zoom = self.webView.pageZoom
                    self.agentCursor.glide(to: CGPoint(x: places[0] * zoom, y: places[1] * zoom))
                    DispatchQueue.main.asyncAfter(deadline: .now() + AgentCursor.glideTime) {
                        MainActor.assumeIsolated {
                            if places.count == 4 { self.agentCursor.glide(to: CGPoint(x: places[2] * zoom, y: places[3] * zoom)) }
                            act()
                        }
                    }
                }
            }
        }
    }

    private func run(
        _ body: String, _ arguments: [String: Any],
        _ done: @escaping @MainActor (String) -> Void, _ fail: @escaping @MainActor (String) -> Void
    ) {
        whenLoaded { self.act(body, arguments, done, fail) }
    }

    private func act(
        _ body: String, _ arguments: [String: Any],
        _ done: @escaping @MainActor (String) -> Void, _ fail: @escaping @MainActor (String) -> Void
    ) {
        guard dialog == nil else { return fail("the page is showing a dialog; the user has to answer it first") }
        webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { result in
            MainActor.assumeIsolated {
                switch result {
                case .success(let value): done(Self.string(value))
                case .failure(let error):
                    let info = (error as NSError).userInfo
                    fail(info["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
                }
            }
        }
    }

    private static func string(_ value: Any?) -> String {
        switch value {
        case nil, is NSNull: "undefined"
        case let text as String: text
        case let number as NSNumber: number.stringValue
        // isValidJSONObject first: an invalid object (e.g. a JS Date) raises an ObjC exception `try?` can't catch.
        case let object? where JSONSerialization.isValidJSONObject(object):
            (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
                .map { String(decoding: $0, as: UTF8.self) } ?? "\(object)"
        case let object?:
            "\(object)"
        }
    }

    private func screenshot(to path: String?, _ done: @escaping @MainActor (String) -> Void, _ fail: @escaping @MainActor (String) -> Void) {
        let path = path ?? NSTemporaryDirectory() + "saltty-browser-\(paneID)-\(Int(Date().timeIntervalSince1970)).png"
        whenLoaded {
            self.webView.takeSnapshot(with: nil) { image, error in
                MainActor.assumeIsolated {
                    guard let image, let tiff = image.tiffRepresentation,
                          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                        return fail("screenshot failed: \(error?.localizedDescription ?? "no image")")
                    }
                    do {
                        try png.write(to: URL(filePath: path))
                        done(path)
                    } catch {
                        fail("can't write \(path): \(error.localizedDescription)")
                    }
                }
            }
        }
    }
}

// The page's console script posts here. Weak, so the web view doesn't keep the pane alive.
private final class ConsoleHandler: NSObject, WKScriptMessageHandler {
    weak var browser: BrowserView?

    init(_ browser: BrowserView) { self.browser = browser }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        MainActor.assumeIsolated {
            if let x = body["scrollX"] as? Double, let y = body["scrollY"] as? Double {
                browser?.scrolled(to: NSPoint(x: x, y: y))
                return
            }
            browser?.logged(body["level"] as? String ?? "log", body["text"] as? String ?? "")
        }
    }
}

private final class FindHandler: NSObject, WKScriptMessageHandler {
    weak var browser: BrowserView?

    init(_ browser: BrowserView) { self.browser = browser }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { if let step = message.body as? Int { browser?.findKey(step) } }
    }
}

private final class SaveHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var browser: BrowserView?

    init(_ browser: BrowserView) { self.browser = browser }

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor (Any?, String?) -> Void
    ) {
        MainActor.assumeIsolated {
            guard browser?.review(message, reply: { replyHandler($0, nil) }) != true else { return }
            replyHandler(nil, browser.map { $0.save(message) } ?? "pane closed")
        }
    }
}

// Tells the tab when it gains or loses focus, so the focus line moves. Also takes the edit keys,
// since saltty has no Edit menu to route them.
final class FocusWebView: WKWebView {
    // Returns true when `esc` was used up and the page shouldn't get it.
    var onEscape: () -> Bool = { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, onEscape() { return }
        super.keyDown(with: event)
    }

    // Only a click or saltty's own move gives the page the keyboard. A page focusing itself, or an agent
    // filling a field, would take typing from the pane you are in.
    private var allowed = false

    func takeFocus() {
        allowed = true
        window?.makeFirstResponder(self)
        allowed = false
    }

    private var clicked: Bool {
        guard let event = NSApp.currentEvent, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) else { return false }
        return ProcessInfo.processInfo.systemUptime - event.timestamp < 0.5
    }

    var mayTakeFocus: Bool { !isHiddenOrHasHiddenAncestor && (allowed || clicked) }

    override func becomeFirstResponder() -> Bool {
        if !mayTakeFocus { return false }
        defer { superview?.superview?.superview?.needsLayout = true }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        defer { superview?.superview?.superview?.needsLayout = true }
        return super.resignFirstResponder()
    }

    // A docked inspector resizes the page.
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        superview?.needsLayout = true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        let action: Selector? = switch event.shortcutCharacters(event.charactersIgnoringModifiers) {
        case "c": #selector(NSText.copy(_:))
        case "v": #selector(NSText.paste(_:))
        case "x": #selector(NSText.cut(_:))
        case "a": #selector(NSText.selectAll(_:))
        default: nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

// The address without its #anchor. `#/…` and `#!…` are routes, so they stay.
func pageKey(_ url: URL) -> String {
    let fragment = url.fragment ?? ""
    return fragment.hasPrefix("/") || fragment.hasPrefix("!") ? url.absoluteString : url.absoluteString.components(separatedBy: "#")[0]
}

// A full URL as is; a bare host gets http for localhost and https otherwise.
func browserURL(from text: String) -> URL? {
    let text = text.trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty, !text.contains(" ") else { return nil }
    if text.contains("://") || text.hasPrefix("file:") { return URL(string: text) }
    let local = text.hasPrefix("localhost") || text.hasPrefix("127.0.0.1")
    return URL(string: (local ? "http://" : "https://") + text)
}

private func errorPage(for url: URL, message: String) -> String {
    func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    return """
    <meta name="color-scheme" content="dark light"><title>Can't open page</title>
    <body style="font: 14px -apple-system; max-width: 32em; margin: 20vh auto; padding: 0 1em">
    <h2>Can't open this page</h2><p>\(escaped(message))</p>
    <p><a href="\(escaped(url.absoluteString))">Try again</a></p>
    """
}

// What the address bar does with `text`: an address as typed, anything else a search; nil to do nothing.
func address(from text: String, search: String?) -> URL? {
    let text = text.trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty else { return nil }
    let host = text.contains(".") || text.contains(":") || text.hasPrefix("localhost")
    if !text.contains(" "), host, let url = browserURL(from: text) { return url }
    guard let search, let query = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
    return URL(string: search.replacingOccurrences(of: "%s", with: query))
}
