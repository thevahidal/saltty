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

    // A pane for a tab taken out of another, page and all.
    init(page: BrowserView, profile: String?) {
        self.profile = profile
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        add(page)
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
        if focused { page.webView.takeFocus() }
        changed()
    }

    func move(_ from: Int, to: Int) {
        guard pages.indices.contains(from), pages.indices.contains(to), from != to else { return }
        let shown = page
        pages.insert(pages.remove(at: from), at: to)
        current = pages.firstIndex(of: shown) ?? 0
        changed()
    }

    // Takes a tab out without closing it; the last tab stays.
    func detach(_ index: Int) -> BrowserView? {
        guard pages.count > 1, pages.indices.contains(index) else { return nil }
        let shown = page
        let taken = pages.remove(at: index)
        taken.removeFromSuperview()
        select(pages.firstIndex(of: shown) ?? min(index, pages.count - 1))
        return taken
    }

    func attach(_ page: BrowserView) { _ = add(page) }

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
        if focused { page.webView.takeFocus() }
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

// The browser's tabs, above its address bar. Drag to reorder; drag off the strip to take one out.
final class BrowserTabStrip: NSView {
    static let height: CGFloat = 26
    var onSelect: (Int) -> Void = { _ in }
    var onClose: (Int) -> Void = { _ in }
    var onNew: () -> Void = {}
    var onMove: (Int, Int) -> Void = { _, _ in }
    // Where in the window a tab was let go off the strip.
    var onDrop: (Int, NSPoint) -> Void = { _, _ in }
    private var titles: [String] = []
    private var current = 0
    private var tabs: [BrowserTabItem] = []
    private var tabWidth: CGFloat = 0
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

    fileprivate static func button(_ symbol: String) -> NSButton {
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
        tabs.forEach { $0.removeFromSuperview() }
        tabs = titles.enumerated().map { index, text in
            let item = BrowserTabItem(index: index, title: text, selected: index == current, strip: self)
            addSubview(item)
            return item
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        tabWidth = min(170, max(0, bounds.width - 40) / CGFloat(max(tabs.count, 1)))
        var x: CGFloat = 8
        for (index, tab) in tabs.enumerated() {
            // Crowded tabs keep ✕ on the current one only.
            tab.showsClose = tabWidth >= 60 || index == current
            tab.frame = NSRect(x: x, y: 3, width: max(0, tabWidth - 2), height: bounds.height - 6)
            x += tabWidth
        }
        add.frame = NSRect(x: x + 2, y: 3, width: 22, height: bounds.height - 6)
    }

    // Double-click on the empty part opens a tab; a drag there moves the pane, like any header.
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onNew() } else { super.mouseDown(with: event) }
    }

    fileprivate func target(for item: BrowserTabItem) -> Int {
        guard tabWidth > 0 else { return item.index }
        return min(max(Int((item.frame.midX - 8) / tabWidth), 0), tabs.count - 1)
    }

    // After the mouse event ends: moving or dropping rebuilds the strip, this tab included.
    fileprivate func released(_ item: BrowserTabItem, offStrip: Bool, at point: NSPoint) {
        let (index, to) = (item.index, target(for: item))
        DispatchQueue.main.async { [self] in
            needsLayout = true
            if offStrip { onDrop(index, point) } else if to != index { onMove(index, to) }
        }
    }

    fileprivate func clicked(_ index: Int) { onSelect(index) }
    fileprivate func closed(_ index: Int) { DispatchQueue.main.async { [self] in onClose(index) } }
    @objc private func newTab() { onNew() }
}

private final class BrowserTabItem: NSView {
    let index: Int
    private let title: String
    private let selected: Bool
    private weak var strip: BrowserTabStrip?
    private let close = BrowserTabStrip.button("xmark")
    private var grab: CGFloat?
    private var moved = false

    var showsClose = true {
        didSet {
            close.isHidden = !showsClose
            needsDisplay = true
        }
    }

    init(index: Int, title: String, selected: Bool, strip: BrowserTabStrip) {
        (self.index, self.title, self.selected, self.strip) = (index, title, selected, strip)
        super.init(frame: .zero)
        toolTip = title
        close.symbolConfiguration = .init(pointSize: 8, weight: .medium)
        close.target = self
        close.action = #selector(closeTab)
        addSubview(close)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        close.frame = NSRect(x: bounds.width - 18, y: 0, width: 18, height: bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        if selected {
            Theme.raised.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: selected ? Theme.text : Theme.faint,
            .paragraphStyle: style,
        ])
        let width = bounds.width - (showsClose ? 24 : 12)
        text.draw(in: NSRect(x: 8, y: (bounds.height - text.size().height) / 2, width: max(0, width), height: text.size().height))
    }

    override func mouseDown(with event: NSEvent) {
        grab = convert(event.locationInWindow, from: nil).x
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let strip, let grab else { return }
        let point = strip.convert(event.locationInWindow, from: nil)
        if abs(point.x - grab - frame.minX) > 4 { moved = true }
        guard moved else { return }
        // Above the others while it follows the pointer.
        strip.addSubview(self, positioned: .above, relativeTo: nil)
        frame.origin.x = min(max(point.x - grab, 0), max(0, strip.bounds.width - frame.width))
    }

    override func mouseUp(with event: NSEvent) {
        defer { grab = nil }
        guard let strip else { return }
        guard moved else { return strip.clicked(index) }
        let point = strip.convert(event.locationInWindow, from: nil)
        let off = point.y < -12 || point.y > strip.bounds.height + 12 || point.x < -12 || point.x > strip.bounds.width + 12
        strip.released(self, offStrip: off, at: event.locationInWindow)
    }

    override func otherMouseUp(with event: NSEvent) { strip?.closed(index) }
    @objc private func closeTab() { strip?.closed(index) }
}
