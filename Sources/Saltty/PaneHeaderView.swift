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
    private static let fullHeight: CGFloat = 30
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
    // The rounded box around the address.
    private let addressBox = NSView()
    private let split = PaneHeaderView.button("rectangle.split.2x1")
    private let close = PaneHeaderView.button("xmark")
    private let suggestions = SuggestionList()
    private let toolsToggle = PaneHeaderView.button("pencil.and.outline")
    private let progress = NSView()
    // Fades out along the top of the focused pane.
    private let focusLine = CAGradientLayer()
    // Only a small handle that shows under the pointer.
    var isGrip = false {
        didSet {
            guard isGrip != oldValue else { return }
            layer?.backgroundColor = (isGrip ? .clear : Theme.panel).cgColor
            subviews.forEach { $0.alphaValue = isGrip ? 0 : 1 }
            focusLine.opacity = isGrip ? 0 : 1
            hovered = false
            needsLayout = true
        }
    }
    private var hovered = false {
        didSet {
            needsDisplay = true
            needsLayout = true
            for tool in [split, close] { tool.animator().alphaValue = hovered && !isGrip ? 1 : 0 }
        }
    }
    private var tabs: BrowserPane? { pane as? BrowserPane }
    private var browser: BrowserView? { tabs?.page }

    init(pane: NSView) {
        self.pane = pane
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        number.wantsLayer = true
        number.layer?.cornerRadius = 4
        number.alignment = .center
        branchIcon.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: nil)
        branchIcon.contentTintColor = Theme.faint
        for label in [name, cwd, branch] { label.lineBreakMode = .byTruncatingTail }
        cwd.lineBreakMode = pane is MirrorPane ? .byTruncatingTail : .byTruncatingMiddle
        address.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        address.textColor = Theme.text
        address.drawsBackground = false
        address.isBordered = false
        address.focusRingType = .none
        addressBox.wantsLayer = true
        addressBox.layer?.backgroundColor = Theme.raised.cgColor
        addressBox.layer?.cornerRadius = 7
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
        split.target = self
        split.action = #selector(splitPane)
        split.toolTip = "Split right (⌘⇧l)"
        close.target = self
        close.action = #selector(closePane)
        close.toolTip = "Close pane"
        for tool in [split, close] {
            tool.symbolConfiguration = .init(pointSize: 10, weight: .medium)
            tool.alphaValue = 0
        }
        progress.wantsLayer = true
        progress.layer?.backgroundColor = Theme.accent.cgColor
        focusLine.colors = [Theme.accent.cgColor, Theme.accent.withAlphaComponent(0).cgColor]
        focusLine.startPoint = CGPoint(x: 0, y: 0.5)
        focusLine.endPoint = CGPoint(x: 0.7, y: 0.5)
        focusLine.zPosition = 1
        strip.onSelect = { [weak self] in
            self?.tabs?.select($0)
            self?.focusPane()
        }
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
            ? [strip, number, back, forward, reload, addressBox, address, toolsToggle]
            : [number, dot, name, cwd, branchIcon, branch]
        (views + [split, close, progress]).forEach(addSubview)
        layer?.addSublayer(focusLine)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    static func button(_ symbol: String) -> NSButton {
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
        if hit === split || hit === close { return hovered ? hit : self }
        if hit === addressBox { return address }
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
        focusPane()
        pressedAt = window?.convertPoint(toScreen: event.locationInWindow)
        tracking = pollPointer { [weak self] in self?.track($0, down: $1) }
    }

    private func focusPane() { (superview as? PaneContainerView)?.focus(pane) }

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

    // `total` is set while the pane is maximized, as a reminder of the others.
    func update(index: Int, focused: Bool, of total: Int? = nil) {
        let color = focused ? Theme.text : Theme.faint
        number.stringValue = total.map { "\(index) of \($0)" } ?? "\(index)"
        number.textColor = focused ? Theme.window : Theme.muted
        number.font = .monospacedSystemFont(ofSize: 11, weight: focused ? .bold : .regular)
        number.layer?.backgroundColor = (focused ? Theme.accent : Theme.raisedBorder).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // A floating pane glows instead.
        focusLine.isHidden = !focused || Theme.look == .floating
        CATransaction.commit()
        if !isGrip { layer?.backgroundColor = (focused ? Theme.raised : Theme.panel).cgColor }
        addressBox.layer?.backgroundColor = (focused ? Theme.raisedBorder : Theme.raised).cgColor
        if let terminal = pane as? TerminalView {
            dot.layer?.backgroundColor = (terminal.status?.color ?? Theme.underline).cgColor
            dot.layer?.pulse(terminal.status == .running)
            name.stringValue = terminal.title ?? terminal.processName ?? ""
            name.textColor = color
            cwd.stringValue = terminal.pwd.map(abbreviatingHome) ?? ""
            branch.stringValue = terminal.pwd.flatMap(gitBranch) ?? ""
        } else if pane is MirrorPane {
            dot.layer?.backgroundColor = Theme.accent.cgColor
            name.stringValue = "saltty mirror"
            name.textColor = color
            cwd.stringValue = focused ? "⌘esc leaves · ⌘⇧esc closes" : ""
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        focusLine.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 2)
        CATransaction.commit()
        // The row below a browser's tabs.
        let top = browser == nil ? 0 : BrowserTabStrip.height
        let h = bounds.height - top
        // The pane's own controls go beside the tabs, not the address.
        let first = browser == nil ? h : top
        number.sizeToFit()
        number.frame = NSRect(x: 9, y: (first - number.frame.height) / 2, width: max(18, number.frame.width + 6), height: number.frame.height)
        close.frame = NSRect(x: bounds.width - 27, y: (first - 20) / 2, width: 20, height: 20)
        split.frame = close.frame.offsetBy(dx: -22, dy: 0)
        split.isHidden = bounds.width < 260
        let controlsEdge = split.isHidden ? close.frame.minX : split.frame.minX
        var x = number.frame.maxX + 8
        if browser != nil {
            strip.frame = NSRect(x: number.frame.maxX, y: 0, width: max(0, controlsEdge - number.frame.maxX), height: top)
            x = 7
            let toolsEdge = bounds.width - 7
            let minAddress: CGFloat = 60
            // With no room for the address, it takes the buttons' place while typing.
            let typing = address.currentEditor() != nil && toolsEdge - x - 100 < minAddress
            var shown = typing ? [] : [back, forward, reload, toolsToggle]
            for button in [forward, toolsToggle, reload, back] where CGFloat(shown.count) * 22 > toolsEdge - x {
                shown.removeAll { $0 === button }
            }
            for button in [back, forward, reload, toolsToggle] { button.isHidden = !shown.contains(button) }
            for button in [back, forward, reload] where !button.isHidden {
                button.frame = NSRect(x: x, y: top + 5, width: 20, height: h - 10)
                x += 22
            }
            toolsToggle.frame = NSRect(x: toolsEdge - 24, y: top + (h - 20) / 2, width: 20, height: 20)
            let edge = typing ? bounds.width : toolsToggle.isHidden ? toolsEdge : toolsToggle.frame.minX
            let room = edge - x - 10
            addressBox.isHidden = !typing && room < minAddress
            addressBox.frame = NSRect(x: x + 4, y: top + 4, width: addressBox.isHidden ? 0 : max(0, room), height: h - 8)
            let line = address.intrinsicContentSize.height
            address.frame = NSRect(x: addressBox.frame.minX + 8, y: addressBox.frame.midY - line / 2, width: max(0, addressBox.frame.width - 16), height: line)
            placeSuggestions()
        } else {
            dot.frame = NSRect(x: x, y: (h - 6) / 2, width: 6, height: 6)
            x = dot.frame.maxX + 8
            // The branch makes way for the buttons only while they show.
            var right = hovered ? controlsEdge - 6 : bounds.width - 12
            let nameSize = fullWidth(name)
            let branchSize = min(fullWidth(branch), bounds.width / 4)
            // The name matters more than the branch.
            let showsBranch = !branch.stringValue.isEmpty && right - x - branchSize - 26 >= min(nameSize, 120)
            branch.isHidden = !showsBranch
            branchIcon.isHidden = !showsBranch
            if showsBranch {
                branch.frame = NSRect(x: right - branchSize, y: (h - branch.frame.height) / 2, width: branchSize, height: branch.frame.height)
                branchIcon.frame = NSRect(x: branch.frame.minX - 16, y: (h - 12) / 2, width: 12, height: 12)
                right = branchIcon.frame.minX - 10
            }
            let room = max(0, right - x)
            name.frame = NSRect(x: x, y: (h - name.frame.height) / 2, width: min(nameSize, max(room / 2, min(room, 120))), height: name.frame.height)
            x = name.frame.maxX + 10
            cwd.frame = NSRect(x: x, y: (h - cwd.frame.height) / 2, width: max(0, right - x), height: cwd.frame.height)
            cwd.isHidden = cwd.frame.width < 40
        }
    }

    // The intrinsic width leaves out the cell's padding, which cuts the text short.
    private func fullWidth(_ label: NSTextField) -> CGFloat { ceil(label.cell?.cellSize.width ?? 0) }

    private var shownAddress: String {
        let address = browser?.url?.absoluteString ?? ""
        return address == "about:blank" ? "" : address
    }

    func editAddress() {
        window?.makeFirstResponder(address)
        needsLayout = true
    }

    // Ready to type where to go.
    func newTab() {
        guard let tabs, let blank = URL(string: "about:blank") else { return }
        shownPage = tabs.open(blank)
        address.stringValue = ""
        editAddress()
    }

    // Both act on the focused pane, as their keys do.
    @objc private func splitPane() {
        guard let container = superview as? PaneContainerView else { return }
        container.focus(pane)
        container.split(.right)
    }

    // After the click finishes, as this can put up a dialog and removes this view.
    @objc private func closePane() {
        DispatchQueue.main.async { [self] in
            guard let container = superview as? PaneContainerView else { return }
            container.focus(pane)
            container.closeFocused()
        }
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

    func controlTextDidEndEditing(_ notification: Notification) {
        suggestions.visits = []
        needsLayout = true
    }

    private func placeSuggestions() {
        guard let superview, suggestions.superview === superview else { return }
        let field = superview.convert(addressBox.frame, from: self)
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
