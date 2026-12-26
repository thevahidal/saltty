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

    // A new tab, shown at once, or next to the current one and `behind` it.
    @discardableResult
    func open(_ url: URL, behind: Bool = false) -> BrowserView { add(BrowserView(url: url, profile: profile), at: behind ? current + 1 : nil, behind: behind) }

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

    private func add(_ page: BrowserView, at index: Int? = nil, behind: Bool = false) -> BrowserView {
        let index = min(index ?? pages.count, pages.count)
        page.frame = bounds
        page.autoresizingMask = [.width, .height]
        addSubview(page)
        page.showTools(showsTools)
        let shown = current
        pages.insert(page, at: index)
        select(behind ? shown : index)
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

    func attach(_ page: BrowserView, at index: Int? = nil) { _ = add(page, at: index) }

    // ⌘h and ⌘l walk the tabs; false at either end, so the move goes on to the next pane.
    func step(_ direction: Direction) -> Bool {
        guard direction == .left || direction == .right else { return false }
        let next = current + (direction == .right ? 1 : -1)
        guard pages.indices.contains(next) else { return false }
        select(next)
        return true
    }

    // Closing the last tab closes the pane. `record` is false for closes that aren't the user's, so Reopen skips them.
    func close(_ index: Int, record: Bool = true) {
        guard pages.indices.contains(index) else { return }
        guard pages.count > 1 else {
            (superview as? PaneContainerView)?.close(self, confirm: false)
            return
        }
        let focused = (window?.firstResponder as? NSView)?.isDescendant(of: self) == true
        let closed = pages.remove(at: index)
        closed.removeFromSuperview()
        if record, let url = closed.url, url.absoluteString != "about:blank" {
            (superview as? PaneContainerView)?.onClosed(.browserTab(url, pane: id, profile: profile))
        }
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
        case .find: page.showFind()
        case .zoom(let step): page.zoom(step)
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
                close(index, record: false)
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
    // A tab dragged off the strip; `.cancelled` also when it comes back.
    var onTear: (BrowserView, PaneDrag) -> Void = { _, _ in }
    private var tabs: [BrowserTabItem] = []
    private var tabWidth: CGFloat = 0
    private let add = BrowserTabStrip.button("plus")
    private struct Press {
        let tab: BrowserTabItem
        // Where on the tab the pointer holds it.
        let grab: CGFloat
        var moved = false
        var torn = false
        var last: NSPoint?
    }
    private var press: Press?
    private var tracking: Timer?
    // Room held open for a tab from elsewhere.
    private var gap: Int?
    private var gliding = false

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

    // Each tab keeps its view, so a title change doesn't end a drag.
    func show(_ items: [(page: BrowserView, title: String)], current: Int) {
        let old = tabs
        tabs = items.map { item in old.first { $0.page === item.page } ?? makeTab(item.page) }
        for tab in old where !tabs.contains(tab) { tab.removeFromSuperview() }
        for (i, tab) in tabs.enumerated() { tab.set(title: items[i].title, selected: i == current) }
        if let press, !tabs.contains(press.tab) { cancelDrag() }
        needsLayout = true
    }

    private func makeTab(_ page: BrowserView) -> BrowserTabItem {
        let tab = BrowserTabItem(page: page, strip: self)
        addSubview(tab)
        return tab
    }

    override func layout() {
        super.layout()
        let held = press.flatMap { $0.moved ? $0.tab : nil }
        let others = tabs.filter { $0 !== held }
        let inside = held != nil && press?.torn == false
        let slots = others.count + (inside || gap != nil ? 1 : 0)
        tabWidth = min(170, max(0, bounds.width - 40) / CGFloat(max(slots, 1)))
        let size = NSSize(width: max(0, tabWidth - 2), height: bounds.height - 6)
        held?.setFrameSize(size)
        let hole = inside ? held.map { slot(at: $0.frame.midX, of: others.count) } : gap
        for (i, tab) in others.enumerated() {
            let slot = i + (hole.map { i >= $0 } == true ? 1 : 0)
            // Crowded tabs keep ✕ on the current one only.
            tab.showsClose = tabWidth >= 60 || tab.selected
            place(tab, NSRect(origin: NSPoint(x: 8 + CGFloat(slot) * tabWidth, y: 3), size: size))
        }
        place(add, NSRect(x: 8 + CGFloat(slots) * tabWidth + 2, y: 3, width: 22, height: bounds.height - 6))
    }

    private func place(_ view: NSView, _ frame: NSRect) {
        if gliding, !view.frame.isEmpty { view.animator().frame = frame } else { view.frame = frame }
    }

    private func slot(at x: CGFloat, of count: Int) -> Int {
        guard tabWidth > 0 else { return 0 }
        return min(max(Int((x - 8) / tabWidth), 0), count)
    }

    private func glide() {
        gliding = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        gliding = false
    }

    // Where a tab let go at this window point would go, or nil off the strip.
    func index(at point: NSPoint) -> Int? {
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return nil }
        let local = convert(point, from: nil)
        return bounds.contains(local) ? slot(at: local.x, of: tabs.count) : nil
    }

    func openGap(at index: Int?) {
        guard index != gap else { return }
        gap = index
        glide()
    }

    // Double-click on the empty part opens a tab; a drag there moves the pane, like any header.
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onNew() } else { super.mouseDown(with: event) }
    }

    fileprivate func pressed(_ tab: BrowserTabItem, with event: NSEvent) {
        cancelDrag()
        press = Press(tab: tab, grab: tab.convert(event.locationInWindow, from: nil).x)
        tracking = pollPointer { [weak self] in self?.track($0, down: $1) }
    }

    // Where the pointer is on screen, and whether the button is still held.
    func track(_ point: NSPoint, down: Bool) {
        if down { dragged(to: point) } else { released(at: point) }
    }

    private func dragged(to screen: NSPoint) {
        guard var press, screen != press.last, let window, let page = press.tab.page else { return }
        press.last = screen
        self.press = press
        let point = convert(window.convertPoint(fromScreen: screen), from: nil)
        // A click that wobbles isn't a drag.
        guard press.moved || abs(point.x - press.grab - press.tab.frame.minX) > 4 || !bounds.contains(point) else { return }
        if !press.moved { addSubview(press.tab, positioned: .above, relativeTo: nil) }
        let wasTorn = press.torn
        press.moved = true
        // Hidden once the drag has opened another tab.
        press.torn = isHiddenOrHasHiddenAncestor || !bounds.insetBy(dx: -12, dy: -12).contains(point)
        self.press = press
        press.tab.alphaValue = press.torn ? 0 : 1
        press.tab.frame.origin.x = min(max(point.x - press.grab, 0), max(0, bounds.width - press.tab.frame.width))
        glide()
        if press.torn {
            onTear(page, .moved(screen))
        } else if wasTorn {
            onTear(page, .cancelled)
        }
    }

    private func released(at screen: NSPoint) {
        guard let press, let index = tabs.firstIndex(of: press.tab) else { return }
        endPress()
        press.tab.alphaValue = 1
        guard press.moved else { return onSelect(index) }
        if press.torn, let page = press.tab.page {
            onTear(page, .dropped(screen))
        } else {
            onMove(index, slot(at: press.tab.frame.midX, of: tabs.count - 1))
        }
        glide()
    }

    // False when there is no drag to cancel.
    @discardableResult
    func cancelDrag() -> Bool {
        guard let press else { return false }
        endPress()
        press.tab.alphaValue = 1
        guard press.moved else { return false }
        if press.torn, let page = press.tab.page { onTear(page, .cancelled) }
        glide()
        return true
    }

    private func endPress() {
        tracking?.invalidate()
        (tracking, press) = (nil, nil)
    }

    fileprivate func closed(_ tab: BrowserTabItem) {
        DispatchQueue.main.async { [self] in
            if let index = tabs.firstIndex(of: tab) { onClose(index) }
        }
    }

    @objc private func newTab() { onNew() }
}

private final class BrowserTabItem: NSView {
    private(set) weak var page: BrowserView?
    private var title = ""
    private(set) var selected = false
    private weak var strip: BrowserTabStrip?
    private let close = BrowserTabStrip.button("xmark")

    var showsClose = true {
        didSet {
            close.isHidden = !showsClose
            needsDisplay = true
        }
    }

    init(page: BrowserView, strip: BrowserTabStrip) {
        (self.page, self.strip) = (page, strip)
        super.init(frame: .zero)
        close.symbolConfiguration = .init(pointSize: 8, weight: .medium)
        close.target = self
        close.action = #selector(closeTab)
        addSubview(close)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    func set(title: String, selected: Bool) {
        guard title != self.title || selected != self.selected else { return }
        (self.title, self.selected) = (title, selected)
        toolTip = title
        needsDisplay = true
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        close.frame = NSRect(x: bounds.width - 18, y: 0, width: 18, height: bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        if selected {
            Theme.raisedBorder.setFill()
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

    override func mouseDown(with event: NSEvent) { strip?.pressed(self, with: event) }

    override func otherMouseUp(with event: NSEvent) { strip?.closed(self) }
    @objc private func closeTab() { strip?.closed(self) }
}
