import AppKit

// A drag of a pane by its header, in screen points.
enum PaneDrag {
    case moved(NSPoint), dropped(NSPoint), cancelled
}

// The row above a pane. A terminal shows where it is; a browser has navigation and an address bar.
final class PaneHeaderView: NSView, NSTextFieldDelegate {
    var onDrag: (PaneDrag) -> Void = { _ in }
    // In screen points.
    private var pressedAt: NSPoint?
    private var dragging = false
    private var last: NSPoint?
    private var tracking: Timer?
    // The browser tab being dragged; nil drags the whole pane.
    private(set) weak var draggedPage: BrowserView?
    private static let fullHeight: CGFloat = 24
    // A lone pane needs no header.
    static func height(paneCount: Int) -> CGFloat { paneCount > 1 ? fullHeight : 0 }
    // A browser also has its tabs.
    static func height(of pane: NSView, paneCount: Int) -> CGFloat {
        let row = height(paneCount: paneCount)
        return pane is BrowserPane && row > 0 ? row + BrowserTabStrip.height : row
    }
    let pane: NSView
    let strip = BrowserTabStrip(frame: .zero)
    // The tab the address bar belongs to.
    private weak var shownPage: BrowserView?
    private let number = NSTextField.mono("", color: Theme.faint)
    private let dot = NSView()
    private let name = NSTextField.mono("", color: Theme.faint)
    private let cwd = NSTextField.mono("", color: Theme.faint)
    private let branchIcon = NSImageView()
    private let branch = NSTextField.mono("", color: Theme.faint)
    private let back = PaneHeaderView.button("chevron.left")
    private let forward = PaneHeaderView.button("chevron.right")
    private let reload = PaneHeaderView.button("arrow.clockwise")
    private let address = NSTextField()
    private let suggestions = SuggestionList()
    private let toolsToggle = PaneHeaderView.button("pencil.and.outline")
    private let progress = NSView()
    private let focusLine = NSView()
    // Only a small handle that shows under the pointer.
    var isGrip = false {
        didSet {
            guard isGrip != oldValue else { return }
            layer?.backgroundColor = (isGrip ? .clear : Theme.panel).cgColor
            subviews.forEach { $0.alphaValue = isGrip ? 0 : 1 }
            hovered = false
            needsLayout = true
        }
    }
    private var hovered = false { didSet { needsDisplay = true } }
    private var tabs: BrowserPane? { pane as? BrowserPane }
    private var browser: BrowserView? { tabs?.page }

    init(pane: NSView) {
        self.pane = pane
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        branchIcon.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: nil)
        branchIcon.contentTintColor = Theme.faint
        for label in [name, cwd, branch] { label.lineBreakMode = .byTruncatingTail }
        cwd.lineBreakMode = .byTruncatingMiddle
        address.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        address.textColor = Theme.text
        address.drawsBackground = true
        address.backgroundColor = Theme.raised
        address.isBordered = false
        address.focusRingType = .none
        address.wantsLayer = true
        address.layer?.cornerRadius = 4
        address.lineBreakMode = .byTruncatingTail
        address.cell?.usesSingleLineMode = true
        address.delegate = self
        back.target = self
        back.action = #selector(goBack)
        forward.target = self
        forward.action = #selector(goForward)
        reload.target = self
        reload.action = #selector(reloadOrStop)
        toolsToggle.target = self
        toolsToggle.action = #selector(toggleTools)
        toolsToggle.toolTip = "Paint tools"
        for view in [progress, focusLine] {
            view.wantsLayer = true
            view.layer?.backgroundColor = Theme.accent.cgColor
        }
        strip.onSelect = { [weak self] in self?.tabs?.select($0) }
        strip.onClose = { [weak self] in self?.tabs?.close($0) }
        strip.onNew = { [weak self] in self?.newTab() }
        strip.onMove = { [weak self] from, to in self?.tabs?.move(from, to: to) }
        strip.onTear = { [weak self] page, drag in
            guard let self, let tabs else { return }
            // A pane's only tab takes the pane with it.
            draggedPage = tabs.pages.count > 1 ? page : nil
            onDrag(drag)
        }
        tabs?.header = self
        suggestions.onPick = { [weak self] in self?.go(to: $0.url) }
        let views: [NSView] = pane is BrowserPane
            ? [strip, number, back, forward, reload, address, toolsToggle]
            : [number, dot, name, cwd, branchIcon, branch]
        (views + [progress, focusLine]).forEach(addSubview)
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

    var title: String { browser?.label ?? name.stringValue }

    // The labels would otherwise keep the mouse from the header.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if isGrip { return hit == nil ? nil : self }
        return [number, dot, name, cwd, branchIcon, branch].contains { $0 === hit } ? self : hit
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        guard isGrip, hovered else { return }
        Theme.raisedBorder.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 4), xRadius: 3, yRadius: 3).fill()
    }

    override func mouseDown(with event: NSEvent) {
        // A dialog can eat the mouse up of an earlier drag.
        cancelDrag()
        draggedPage = nil
        pressedAt = window?.convertPoint(toScreen: event.locationInWindow)
        tracking = pollPointer { [weak self] in self?.track($0, down: $1) }
    }

    // Where the pointer is on screen, and whether the button is still held.
    func track(_ point: NSPoint, down: Bool) {
        guard let pressedAt else { return }
        guard down else {
            let was = dragging
            endPress()
            if was { onDrag(.dropped(point)) }
            return
        }
        // A click that wobbles isn't a drag.
        guard point != last, dragging || hypot(point.x - pressedAt.x, point.y - pressedAt.y) > 4 else { return }
        (dragging, last) = (true, point)
        onDrag(.moved(point))
    }

    private func endPress() {
        tracking?.invalidate()
        (tracking, pressedAt, last, dragging) = (nil, nil, nil, false)
    }

    // False when there is no drag to cancel.
    @discardableResult
    func cancelDrag() -> Bool {
        let was = dragging
        endPress()
        if was { onDrag(.cancelled) }
        return strip.cancelDrag() || was
    }

    // The pane, its tab or its window went away mid-drag.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            cancelDrag()
            suggestions.removeFromSuperview()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    func update(index: Int, focused: Bool) {
        let color = focused ? Theme.text : Theme.faint
        number.stringValue = "\(index)"
        number.textColor = color
        focusLine.isHidden = !focused
        if let terminal = pane as? TerminalView {
            dot.layer?.backgroundColor = (terminal.status?.color ?? Theme.underline).cgColor
            name.stringValue = terminal.title ?? terminal.processName ?? ""
            name.textColor = color
            cwd.stringValue = terminal.pwd.map(abbreviatingHome) ?? ""
            let branchName = terminal.pwd.flatMap(gitBranch)
            branch.stringValue = branchName ?? ""
            branchIcon.isHidden = branchName == nil
        } else if let tabs, let browser {
            strip.show(tabs.pages.map { ($0, $0.url?.absoluteString == "about:blank" ? "New tab" : $0.label) }, current: tabs.current)
            back.isEnabled = browser.webView.canGoBack
            forward.isEnabled = browser.webView.canGoForward
            let loading = browser.webView.isLoading
            reload.image = NSImage(systemSymbolName: loading ? "xmark" : "arrow.clockwise", accessibilityDescription: nil)
            // Another tab: what was typed was for the old one.
            if browser !== shownPage, address.currentEditor() != nil {
                address.abortEditing()
                suggestions.visits = []
                browser.webView.takeFocus()
            }
            shownPage = browser
            toolsToggle.contentTintColor = tabs.showsTools ? Theme.selected : Theme.muted
            // Leave what's being typed alone.
            if address.currentEditor() == nil { address.stringValue = shownAddress }
            progress.isHidden = !loading
            progress.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width * browser.webView.estimatedProgress, height: 1)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        focusLine.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        // The row below a browser's tabs.
        let top = browser == nil ? 0 : BrowserTabStrip.height
        let h = bounds.height - top
        strip.frame = NSRect(x: 0, y: 0, width: bounds.width, height: top)
        place(number, x: 10)
        number.frame.origin.y = top + (h - number.frame.height) / 2
        var x = number.frame.maxX + 8
        if browser != nil {
            for button in [back, forward, reload] {
                button.frame = NSRect(x: x, y: top + 2, width: 20, height: h - 4)
                x += 22
            }
            toolsToggle.frame = NSRect(x: bounds.width - 28, y: top + 2, width: 20, height: h - 4)
            address.frame = NSRect(x: x + 4, y: top + 3, width: max(0, toolsToggle.frame.minX - x - 10), height: h - 6)
            placeSuggestions()
        } else {
            dot.frame = NSRect(x: x, y: (h - 6) / 2, width: 6, height: 6)
            x = dot.frame.maxX + 8
            var right = bounds.width - 10
            if !branch.stringValue.isEmpty {
                let width = min(branch.intrinsicContentSize.width, bounds.width / 4)
                branch.frame = NSRect(x: right - width, y: (h - branch.frame.height) / 2, width: width, height: branch.frame.height)
                branchIcon.frame = NSRect(x: branch.frame.minX - 16, y: (h - 12) / 2, width: 12, height: 12)
                right = branchIcon.frame.minX - 10
            }
            let nameWidth = min(name.intrinsicContentSize.width, max(0, right - x) / 2)
            name.frame = NSRect(x: x, y: (h - name.frame.height) / 2, width: nameWidth, height: name.frame.height)
            x = name.frame.maxX + 10
            cwd.frame = NSRect(x: x, y: (h - cwd.frame.height) / 2, width: max(0, right - x), height: cwd.frame.height)
        }
    }

    private func place(_ label: NSTextField, x: CGFloat) {
        label.sizeToFit()
        label.frame.origin = CGPoint(x: x, y: (bounds.height - label.frame.height) / 2)
    }

    private var shownAddress: String {
        let address = browser?.url?.absoluteString ?? ""
        return address == "about:blank" ? "" : address
    }

    func editAddress() {
        window?.makeFirstResponder(address)
    }

    // Ready to type where to go.
    func newTab() {
        guard let tabs, let blank = URL(string: "about:blank") else { return }
        shownPage = tabs.open(blank)
        address.stringValue = ""
        window?.makeFirstResponder(address)
    }

    @objc private func toggleTools() { tabs?.showsTools.toggle() }
    @objc private func goBack() { browser?.webView.goBack() }
    @objc private func goForward() { browser?.webView.goForward() }
    @objc private func reloadOrStop() { browser?.reloadOrStop() }

    func controlTextDidChange(_ notification: Notification) {
        suggestions.visits = History.of(tabs?.profile).matches(address.stringValue)
        // Over the page, so it can't be inside this row.
        superview?.addSubview(suggestions)
        placeSuggestions()
    }

    func controlTextDidEndEditing(_ notification: Notification) { suggestions.visits = [] }

    private func placeSuggestions() {
        guard let superview, suggestions.superview === superview else { return }
        let field = superview.convert(address.frame, from: self)
        suggestions.frame = NSRect(x: field.minX, y: field.maxY + 4, width: field.width, height: suggestions.height)
    }

    private func go(to text: String) {
        guard let browser else { return }
        browser.go(text)
        browser.webView.takeFocus()
    }

    // Enter goes there, Esc puts the old address back; both hand focus to the page. Arrows and Tab walk the suggestions.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let browser else { return false }
        if selector == #selector(insertNewline(_:)) {
            browser.go(suggestions.picked?.url ?? address.stringValue)
        } else if selector == #selector(cancelOperation(_:)) {
            address.stringValue = shownAddress
        } else if !suggestions.visits.isEmpty, [#selector(moveDown(_:)), #selector(insertTab(_:))].contains(selector) {
            suggestions.step(1)
            return true
        } else if !suggestions.visits.isEmpty, [#selector(moveUp(_:)), #selector(insertBacktab(_:))].contains(selector) {
            suggestions.step(-1)
            return true
        } else {
            return false
        }
        browser.webView.takeFocus()
        return true
    }
}

func abbreviatingHome(_ path: String) -> String {
    let home = NSHomeDirectory()
    if path == home { return "~" }
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}
