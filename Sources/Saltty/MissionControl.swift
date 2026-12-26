import AppKit

// Every tab of every window as a small live card. Agents that need you come first.
final class MissionControl: NSView, NSTextFieldDelegate {
    enum Result { case stay, close, open(PaneContainerView) }

    private var cards: [MissionCard]
    private let field = NSTextField()
    private var selected: Int
    private var columns = 1
    private var timer: Timer?
    // Who the answer being typed is for, even if another agent asks meanwhile.
    private weak var asking: TerminalView?
    // Fires when a card is clicked.
    var onOpen: (PaneContainerView) -> Void = { _ in }
    var isTyping: Bool { !field.isHidden }

    // `names` are the tabs' names in the same order; `current` is the tab being looked at.
    init(tabs: [PaneContainerView], names: [String], current: PaneContainerView) {
        let order = Self.order(tabs.map(\.status))
        cards = order.enumerated().map { MissionCard(tab: tabs[$1], name: names[$1], number: $0 + 1) }
        selected = cards.first?.tab.status == .waiting ? 0 : cards.firstIndex { $0.tab === current } ?? 0
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.window.cgColor
        cards.forEach(addSubview)
        field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        field.textColor = Theme.text
        field.backgroundColor = Theme.raised
        field.isBordered = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.delegate = self
        field.isHidden = true
        addSubview(field)
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.cards.forEach { $0.refresh() } }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    // Takes focus from the terminal under it, so keys that pass through don't reach it.
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {}

    // Waiting agents first, then finished ones; the rest stay in tab order.
    static func order(_ statuses: [PaneStatus?]) -> [Int] {
        let rank = { (status: PaneStatus?) in status == .waiting ? 0 : status == .done ? 1 : 2 }
        return statuses.indices.sorted { (rank(statuses[$0]), $0) < (rank(statuses[$1]), $1) }
    }

    // The column count that makes cards shaped like the window as big as they can be.
    static func columns(for count: Int, in size: CGSize, gap: CGFloat) -> Int {
        let scale = { (columns: Int) in
            let rows = (count + columns - 1) / columns
            return min((size.width - gap * CGFloat(columns + 1)) / CGFloat(columns) / size.width,
                       (size.height - gap * CGFloat(rows + 1)) / CGFloat(rows) / size.height)
        }
        return (1...max(count, 1)).max { scale($0) < scale($1) } ?? 1
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let gap: CGFloat = 18
        columns = Self.columns(for: cards.count, in: bounds.size, gap: gap)
        let rows = (cards.count + columns - 1) / columns
        let scale = min(0.6, (bounds.width - gap * CGFloat(columns + 1)) / CGFloat(columns) / bounds.width,
                        (bounds.height - gap * CGFloat(rows + 1)) / CGFloat(rows) / bounds.height)
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let top = (bounds.height - CGFloat(rows) * (size.height + gap) + gap) / 2
        for (i, card) in cards.enumerated() {
            let row = i / columns
            let inRow = min(columns, cards.count - row * columns)
            let left = (bounds.width - CGFloat(inRow) * (size.width + gap) + gap) / 2
            card.frame = CGRect(x: left + CGFloat(i % columns) * (size.width + gap), y: top + CGFloat(row) * (size.height + gap), width: size.width, height: size.height)
        }
        mark()
    }

    // The tab you were in shrinks into its card.
    func zoomOut(from tab: PaneContainerView) {
        layoutSubtreeIfNeeded()
        for card in cards {
            if card.tab === tab {
                card.layer?.zPosition = 1
                card.spring(from: bounds)
            } else {
                card.spring(from: card.frame.insetBy(dx: card.frame.width * 0.08, dy: card.frame.height * 0.08))
            }
        }
    }

    // The card grows back into its tab.
    func zoomIn(to tab: PaneContainerView, then done: @escaping @MainActor () -> Void) {
        timer?.invalidate()
        field.isHidden = true
        guard !reducesMotion, let card = cards.first(where: { $0.tab === tab }) else { return done() }
        let old = card.shownFrame
        cards.forEach { $0.layer?.zPosition = $0 === card ? 2 : 0 }
        card.frame = bounds
        card.layoutSubtreeIfNeeded()
        card.spring(from: old)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { MainActor.assumeIsolated(done) }
    }

    func stop() { timer?.invalidate() }

    func key(_ key: String) -> Result {
        guard !cards.isEmpty else { return .close }
        switch key {
        case "h", "\u{F702}": selected -= 1
        case "l", "\u{F703}": selected += 1
        case "k", "\u{F700}": if selected >= columns { selected -= columns }
        case "j", "\u{F701}": selected += columns
        case "\r": return .open(cards[selected].tab)
        case "i": answer()
        case "\u{1b}", "q", " ": return .close
        default: if let n = Int(key), cards.indices.contains(n - 1) { return .open(cards[n - 1].tab) }
        }
        selected = min(max(selected, 0), cards.count - 1)
        mark()
        return .stay
    }

    private func mark() {
        for (i, card) in cards.enumerated() { card.isSelected = i == selected }
        let card = cards.indices.contains(selected) ? cards[selected].frame : .zero
        field.frame = CGRect(x: card.minX + 10, y: card.maxY - 30, width: max(0, card.width - 20), height: 22)
    }

    // Only where an agent is: elsewhere the text would run as a command.
    private func answer() {
        guard let pane = cards[selected].tab.askingPane else { return NSSound.beep() }
        asking = pane
        field.placeholderString = "answer the agent, ⏎ to send"
        field.stringValue = ""
        field.isHidden = false
        window?.makeFirstResponder(field)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard [#selector(insertNewline(_:)), #selector(cancelOperation(_:))].contains(selector) else { return false }
        let text = field.stringValue
        if selector == #selector(insertNewline(_:)), !text.isEmpty, asking?.answer(text) != true {
            NSSound.beep()
            field.placeholderString = asking?.hasAgent == true ? "it wants a number from the list" : "the agent is gone"
            field.stringValue = ""
            return true
        }
        window?.makeFirstResponder(self)
        return true
    }

    // However it ends, a click elsewhere too, so the keys work again.
    func controlTextDidEndEditing(_ notification: Notification) { field.isHidden = true }

    // Its tab closed.
    func drop(_ tab: PaneContainerView) {
        guard let i = cards.firstIndex(where: { $0.tab === tab }) else { return }
        if i == selected, isTyping { window?.makeFirstResponder(self) }
        cards.remove(at: i).removeFromSuperview()
        if i < selected || selected == cards.count { selected = max(0, selected - 1) }
        needsLayout = true
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let card = cards.first(where: { $0.frame.contains(point) }) { onOpen(card.tab) }
    }
}

final class MissionCard: NSView {
    let tab: PaneContainerView
    private let name: NSTextField
    private let number: NSTextField
    private let dot = NSView()
    private let picture = CALayer()
    private let question = NSTextField(wrappingLabelWithString: "")
    private var tiles: [(pane: NSView, layer: CALayer)] = []
    private var ticks = 0
    var isSelected = false { didSet { restyle() } }

    init(tab: PaneContainerView, name: String, number: Int) {
        self.tab = tab
        self.name = .mono(name, size: 12, color: Theme.text, weight: .medium)
        self.number = .mono("\(number)", size: 12, color: Theme.faint)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.card.cgColor
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.shadowColor = Theme.accent.cgColor
        layer?.shadowOffset = .zero
        layer?.shadowRadius = 14
        picture.masksToBounds = true
        picture.cornerRadius = 6
        layer?.addSublayer(picture)
        for pane in tab.allPanes {
            let tile = CALayer()
            tile.backgroundColor = Theme.window.cgColor
            tile.masksToBounds = true
            // A page can only be pictured, not mirrored.
            DragPreview.Tile(pane).web?.takeSnapshot(with: nil) { image, _ in MainActor.assumeIsolated { tile.contents = image } }
            picture.addSublayer(tile)
            tiles.append((pane, tile))
        }
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        question.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        question.textColor = Theme.text
        question.drawsBackground = true
        question.backgroundColor = Theme.raised
        question.maximumNumberOfLines = 7
        question.isHidden = true
        [self.number, self.name, dot, question].forEach(addSubview)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func refresh() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (pane, layer) in tiles where pane is TerminalView { layer.contents = pane.layer?.contents }
        CATransaction.commit()
        if ticks % 5 == 0 {
            let lines = (tab.status == .waiting ? tab.askingPane?.readScreen(visibleOnly: true) ?? [] : []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            question.stringValue = lines.suffix(7).joined(separator: "\n")
            question.isHidden = lines.isEmpty
            restyle()
            needsLayout = true
        }
        ticks += 1
    }

    private func restyle() {
        let status = tab.status
        dot.isHidden = status == nil
        dot.layer?.backgroundColor = status?.color.cgColor
        dot.layer?.pulse(status == .running)
        layer?.borderColor = (isSelected || status == .waiting ? Theme.accent : Theme.raisedBorder).cgColor
        layer?.borderWidth = isSelected ? 2 : 1
        layer?.shadowOpacity = status == .waiting ? 0.45 : isSelected ? 0.2 : 0
    }

    override func layout() {
        super.layout()
        number.setFrameOrigin(NSPoint(x: 10, y: 14 - number.frame.height / 2))
        dot.frame = NSRect(x: number.frame.maxX + 8, y: 11, width: 6, height: 6)
        let left = (dot.isHidden ? number : dot).frame.maxX + 8
        name.frame = NSRect(x: left, y: 14 - name.frame.height / 2, width: max(0, bounds.width - left - 10), height: name.frame.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = CGRect(x: 6, y: 28, width: max(0, bounds.width - 12), height: max(0, bounds.height - 34))
        for ((_, layer), place) in zip(tiles, tab.outline) {
            layer.frame = CGRect(x: place.minX * picture.bounds.width, y: place.minY * picture.bounds.height,
                                 width: place.width * picture.bounds.width, height: place.height * picture.bounds.height).insetBy(dx: 1, dy: 1)
        }
        CATransaction.commit()
        let height = min(question.sizeThatFits(NSSize(width: bounds.width - 12, height: 1000)).height, max(0, bounds.height - 34))
        question.frame = NSRect(x: 6, y: bounds.height - 6 - height, width: max(0, bounds.width - 12), height: height)
    }
}

extension WindowView {
    func startMission() {
        let tabs = Self.all.flatMap { view in view.tabs.map { ($0, view.name(of: $0)) } }
        let view = MissionControl(tabs: tabs.map(\.0), names: tabs.map(\.1), current: panes)
        view.onOpen = { [weak self] in self?.leaveMission(to: $0) }
        addSubview(view, positioned: .below, relativeTo: bar)
        mission = view
        window?.makeFirstResponder(view)
        needsLayout = true
        layoutSubtreeIfNeeded()
        view.zoomOut(from: panes)
    }

    func leaveMission(to tab: PaneContainerView) {
        guard let view = mission else { return }
        view.zoomIn(to: tab) { [weak self, weak view] in
            guard let self, let view, mission === view else { return }
            endMission()
            Self.reveal(tab)
        }
    }

    func endMission() {
        guard let view = mission else { return }
        view.stop()
        view.removeFromSuperview()
        mission = nil
        if !tabs.isEmpty { panes.restoreFocus() }
    }
}
