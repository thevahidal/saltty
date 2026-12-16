import AppKit
import WebKit

// The browser as a pane: one BrowserView per tab, the current one on top.
final class BrowserPane: NSView {
    let id = PaneID.next()
    // Whose logins its pages use; nil is the shared default.
    let profile: String?
    // Its address bar is there.
    weak var header: PaneHeaderView?
    private(set) var pages: [BrowserView] = []
    private(set) var current = 0
    var page: BrowserView { pages[current] }
    // Whether the paint toolbar floats over the pages.
    var showsTools = true {
        didSet {
            pages.forEach { $0.showTools(showsTools) }
            changed()
        }
    }

    init(urls: [URL], current: Int = 0, profile: String? = nil) {
        self.profile = profile
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        urls.forEach { open($0) }
        select(min(max(current, 0), pages.count - 1))
    }

    convenience init(url: URL, profile: String? = nil) { self.init(urls: [url], profile: profile) }

    required init?(coder: NSCoder) { fatalError("not supported") }

    // A new tab, shown at once.
    @discardableResult
    func open(_ url: URL) -> BrowserView { add(BrowserView(url: url, profile: profile)) }

    // An open tab with the URL is reloaded; else `owner`'s tab takes it, or a blank one if there is no owner, else a new tab.
    // `replace` always loads into the current tab, and `new` skips `owner`'s.
    func show(_ url: URL, replace: Bool = false, owner: Int? = nil, new: Bool = false) {
        if !replace, let index = pages.firstIndex(where: { $0.url == url }) {
            select(index)
        } else if !replace, !new, let index = tab(of: owner) {
            select(index)
        } else if replace || owner == nil && (page.url == nil || page.url?.absoluteString == "about:blank") {
            // Loads into the current tab, whoever's it is.
        } else {
            open(url).owner = owner
            return
        }
        page.load(url)
    }

    // The current tab if it is `owner`'s, else its newest.
    func tab(of owner: Int?) -> Int? {
        guard let owner else { return nil }
        return page.owner == owner ? current : pages.lastIndex { $0.owner == owner }
    }

    // The tab for a window a page opened.
    func adopt(_ configuration: WKWebViewConfiguration) -> BrowserView { add(BrowserView(url: nil, profile: profile, configuration: configuration)) }

    private func add(_ page: BrowserView) -> BrowserView {
        page.frame = bounds
        page.autoresizingMask = [.width, .height]
        addSubview(page)
        page.showTools(showsTools)
        pages.append(page)
        select(pages.count - 1)
        return page
    }

    // What to save: the tabs that have an address, and which of them is current.
    var saved: LayoutSpec? {
        let live = pages.filter { $0.url != nil }
        let urls = live.compactMap { $0.url?.absoluteString }
        let index = live.firstIndex(of: page) ?? 0
        guard !urls.isEmpty else { return nil }
        return urls.count > 1 ? .browser(url: urls[index], tabs: urls, current: index, profile: profile) : .browser(url: urls[0], profile: profile)
    }

    func select(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        // Focus follows only if it was already in this pane, so agents don't take it from the terminal.
        let focused = (window?.firstResponder as? NSView)?.isDescendant(of: self) == true
        current = index
        for (i, page) in pages.enumerated() { page.isHidden = i != index }
        if focused { window?.makeFirstResponder(page.webView) }
        changed()
    }

    // ⌘h and ⌘l walk the tabs; false at either end, so the move goes on to the next pane.
    func step(_ direction: Direction) -> Bool {
        guard direction == .left || direction == .right else { return false }
        let next = current + (direction == .right ? 1 : -1)
        guard pages.indices.contains(next) else { return false }
        select(next)
        return true
    }

    // Closing the last tab closes the pane.
    func close(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        guard pages.count > 1 else {
            (superview as? PaneContainerView)?.close(self, confirm: false)
            return
        }
        let focused = (window?.firstResponder as? NSView)?.isDescendant(of: self) == true
        pages.remove(at: index).removeFromSuperview()
        select(current > index ? current - 1 : min(current, pages.count - 1))
        if focused { window?.makeFirstResponder(page.webView) }
    }

    func run(_ command: BrowserCommand) {
        switch command {
        case .reload: page.reloadOrStop()
        case .back: page.webView.goBack()
        case .forward: page.webView.goForward()
        case .newTab: header?.newTab()
        case .closeTab: close(current)
        case .address: header?.editAddress()
        case .stepTab(let step): select((current + step + pages.count) % pages.count)
        case .showTools: showsTools = true
        case .hideTools: showsTools = false
        case .tool(let tool):
            showsTools = true
            page.bar.choose(tool)
        case .color: page.bar.nextColor()
        case .width: page.bar.nextWidth()
        case .undo: page.bar.undoMark()
        case .redo: page.bar.redoMark()
        case .clear: page.bar.clearMarks()
        case .send: page.bar.sendToChat()
        }
    }

    func changed() {
        superview?.needsLayout = true
        (superview as? PaneContainerView)?.onChange()
    }

    // `args["tab"]` counts from 1.
    func perform(_ args: [String: String], reply: @escaping @Sendable (Response) -> Void) {
        let action = args["action"] ?? ""
        guard ["tabs", "switch", "close"].contains(action) else { return page.perform(args, reply: reply) }
        if action != "tabs" {
            let index = args["tab"].flatMap { Int($0) }.map { $0 - 1 } ?? current
            guard pages.indices.contains(index) else { return reply(.failure("no tab \(index + 1)")) }
            if action == "switch" {
                select(index)
            } else if pages.count > 1 {
                close(index)
            } else {
                // Reply first: this removes the pane.
                reply(Response(ok: true, pane: id, text: "closed the browser pane"))
                return close(index)
            }
        }
        let caller = args["caller"].flatMap { Int($0) }
        let lines = pages.enumerated().map { i, page in
            "\(i + 1)\(i == current ? " *" : "") \"\(page.label)\" \(page.url?.absoluteString ?? "")"
                + (caller != nil && page.owner == caller ? " (yours)" : "")
        }
        reply(Response(ok: true, pane: id, text: lines.joined(separator: "\n")))
    }
}

// The browser's tabs, above its address bar.
final class BrowserTabStrip: NSView {
    static let height: CGFloat = 26
    var onSelect: (Int) -> Void = { _ in }
    var onClose: (Int) -> Void = { _ in }
    var onNew: () -> Void = {}
    private var titles: [String] = []
    private var current = 0
    private var tabs: [(pill: NSView, title: NSButton, close: NSButton)] = []
    private let add = BrowserTabStrip.button("plus")

    override init(frame: NSRect) {
        super.init(frame: frame)
        add.target = self
        add.action = #selector(newTab)
        add.toolTip = "New tab"
        addSubview(add)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    private static func button(_ symbol: String) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage(), target: nil, action: nil)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = Theme.muted
        return button
    }

    // Rebuilds only on a change, so a click isn't lost to a page's progress updates.
    func show(_ titles: [String], current: Int) {
        guard titles != self.titles || current != self.current else { return }
        self.titles = titles
        self.current = current
        tabs.forEach { $0.pill.removeFromSuperview(); $0.title.removeFromSuperview(); $0.close.removeFromSuperview() }
        tabs = titles.enumerated().map { index, text in
            let title = NSButton(title: "", target: self, action: #selector(selectTab(_:)))
            title.isBordered = false
            let pill = NSView()
            pill.wantsLayer = true
            pill.layer?.cornerRadius = 4
            pill.layer?.backgroundColor = index == current ? Theme.raised.cgColor : nil
            title.attributedTitle = NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: index == current ? Theme.text : Theme.faint,
            ])
            title.cell?.lineBreakMode = .byTruncatingTail
            title.toolTip = text
            title.tag = index
            let close = Self.button("xmark")
            close.symbolConfiguration = .init(pointSize: 8, weight: .medium)
            close.target = self
            close.action = #selector(closeTab(_:))
            close.tag = index
            addSubview(pill)
            addSubview(title)
            addSubview(close)
            return (pill, title, close)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = min(170, max(0, bounds.width - 40) / CGFloat(max(tabs.count, 1)))
        var x: CGFloat = 8
        for (index, tab) in tabs.enumerated() {
            // Crowded tabs keep ✕ on the current one only.
            tab.close.isHidden = width < 60 && index != current
            let close: CGFloat = tab.close.isHidden ? 0 : 18
            tab.pill.frame = NSRect(x: x, y: 3, width: max(0, width - 2), height: bounds.height - 6)
            tab.title.frame = NSRect(x: x, y: 3, width: max(0, width - close - 2), height: bounds.height - 6)
            tab.close.frame = NSRect(x: tab.title.frame.maxX, y: 3, width: close, height: bounds.height - 6)
            x += width
        }
        add.frame = NSRect(x: x + 2, y: 3, width: 22, height: bounds.height - 6)
    }

    @objc private func selectTab(_ sender: NSButton) { onSelect(sender.tag) }
    @objc private func closeTab(_ sender: NSButton) { onClose(sender.tag) }
    @objc private func newTab() { onNew() }
}
