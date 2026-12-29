import AppKit

// The panes waiting out of sight while another is maximized, as small live pictures along the bottom.
final class PaneDock: PassThroughView {
    private static let gap: CGFloat = 8
    var onPick: (NSView) -> Void = { _ in }
    private var thumbs: [PaneThumb] = []
    private var peek: PaneThumb?
    private var timer: Timer?
    private var area = CGRect.zero
    // Too many for two rows go on one that scrolls.
    private var scrolls = false
    private var scroll: CGFloat = 0
    // How many come before the maximized pane.
    private var before = -1
    private static let scrollingWidth: CGFloat = 104

    // Two lower rows once one gets too narrow, unless those would be too.
    static func rows(for count: Int, in width: CGFloat) -> Int {
        let fitting = Int((width + gap) / (76 + gap))
        return count > fitting && count <= 2 * fitting ? 2 : 1
    }

    static func scrolls(_ count: Int, in width: CGFloat) -> Bool { count > 2 * Int((width + gap) / (76 + gap)) }

    // Puts the place between the `before`th picture and the next in the middle, without going past the ends.
    static func scroll(centering before: Int, of count: Int, in width: CGFloat) -> CGFloat {
        clamp((scrollingWidth + gap) * CGFloat(before) - gap / 2 - width / 2, count, width)
    }

    private static func clamp(_ scroll: CGFloat, _ count: Int, _ width: CGFloat) -> CGFloat {
        max(0, min(scroll, (scrollingWidth + gap) * CGFloat(count) - gap - width))
    }

    // What it takes from the maximized pane, with the gap between them.
    static func height(for count: Int, in width: CGFloat) -> CGFloat { rows(for: count, in: width) == 2 ? 2 * (54 + gap) : 88 + gap }

    override var isFlipped: Bool { true }

    // Only the pictures take clicks, and the strip scrolls; the rest is the panes'.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let point = convert(point, from: superview)
        let strip = thumbs.first.map { point.y >= $0.frame.minY } ?? false
        return thumbs.first { !$0.isHidden && $0.frame.contains(point) } ?? (scrolls && strip && point.y <= area.maxY ? self : nil)
    }

    func thumb(of pane: NSView) -> PaneThumb? { thumbs.first { $0.header.pane === pane } }

    // `area` is where panes go. `from` is where a pane was on screen, for one that just left it.
    func show(_ others: [(header: PaneHeaderView, number: Int)], in area: CGRect, from: (NSView) -> CGRect) {
        let before = others.enumerated().first { $0.element.number != $0.offset + 1 }?.offset ?? others.count
        // Everything moves from under the pointer.
        if area != self.area || scrolls && before != self.before { endHover() }
        scrolls = Self.scrolls(others.count, in: area.width)
        if area.width != self.area.width || others.count != thumbs.count || before != self.before {
            scroll = Self.scroll(centering: before, of: others.count, in: area.width)
        }
        self.area = area
        self.before = before
        let old = thumbs
        thumbs = others.map { other in
            old.first { $0.header === other.header } ?? PaneThumb(header: other.header)
        }
        old.filter { thumb in !thumbs.contains { $0 === thumb } }.forEach { $0.removeFromSuperview() }
        if let peek, !thumbs.contains(where: { $0.header === peek.header }) { hover(nil) }
        for (i, thumb) in thumbs.enumerated() {
            let before = thumb.shownFrame
            thumb.frame = place(i)
            thumb.isHidden = isOut(thumb)
            thumb.update(number: others[i].number)
            if thumb.superview == nil {
                thumb.onClick = { [weak self, unowned thumb] in self?.onPick(thumb.header.pane) }
                thumb.onHover = { [weak self, unowned thumb] over in self?.hover(over ? thumb : nil) }
                addSubview(thumb)
                thumb.layoutSubtreeIfNeeded()
                thumb.spring(from: from(thumb.header.pane))
            } else if before != thumb.frame {
                thumb.spring(from: before)
            }
        }
        if thumbs.isEmpty {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self.map { dock in dock.isHiddenOrHasHiddenAncestor ? () : (dock.thumbs.filter { !$0.isHidden } + [dock.peek].compactMap { $0 }).forEach { $0.refresh() } } }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    private func place(_ i: Int) -> CGRect {
        let rows = Self.rows(for: thumbs.count, in: area.width)
        let columns = max(1, (thumbs.count + rows - 1) / rows)
        let height: CGFloat = rows == 2 ? 54 : 88
        let width = scrolls ? Self.scrollingWidth : min(height * 1.6, (area.width + Self.gap) / CGFloat(columns) - Self.gap)
        let row = i / columns
        let inRow = min(columns, thumbs.count - row * columns)
        let left = scrolls ? area.minX - scroll : area.midX - (CGFloat(inRow) * (width + Self.gap) - Self.gap) / 2
        return CGRect(x: left + CGFloat(i % columns) * (width + Self.gap),
                      y: area.maxY - CGFloat(rows - row) * (height + Self.gap) + Self.gap, width: width, height: height)
    }

    private func isOut(_ thumb: PaneThumb) -> Bool { scrolls && (thumb.frame.maxX <= 0 || thumb.frame.minX >= area.maxX + area.minX) }

    override func scrollWheel(with event: NSEvent) {
        guard scrolls else { return super.scrollWheel(with: event) }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        // A wheel counts lines.
        scroll = Self.clamp(scroll - (event.hasPreciseScrollingDeltas ? delta : delta * 24), thumbs.count, area.width)
        endHover()
        for (i, thumb) in thumbs.enumerated() {
            thumb.frame = place(i)
            thumb.isHidden = isOut(thumb)
        }
    }

    // Another tab is shown, and no exit comes.
    override func viewDidHide() {
        super.viewDidHide()
        endHover()
    }

    private func endHover() {
        thumbs.forEach { $0.hovered = false }
        hover(nil)
    }

    // The tab went away.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        timer?.invalidate()
        timer = nil
    }

    // A bigger picture over the one under the pointer, which slides along with it.
    private func hover(_ thumb: PaneThumb?) {
        let old = peek
        peek = nil
        old?.removeFromSuperview()
        guard let thumb else { return }
        let pane = thumb.header.pane.frame.size
        let scale = min(area.width * 0.5 / max(pane.width, 1), area.height * 0.5 / max(pane.height, 1), 0.8)
        let size = CGSize(width: pane.width * scale, height: pane.height * scale + PaneThumb.caption)
        let big = PaneThumb(header: thumb.header)
        let top = thumbs.map(\.frame.minY).min() ?? thumb.frame.minY
        big.frame = CGRect(x: min(max(thumb.frame.midX - size.width / 2, area.minX), area.maxX - size.width),
                           y: top - 10 - size.height, width: size.width, height: size.height)
        big.update(number: thumb.number)
        big.isRaised = true
        addSubview(big)
        big.layoutSubtreeIfNeeded()
        big.spring(from: old?.frame ?? thumb.frame)
        peek = big
    }
}

final class PaneThumb: NSView {
    static let caption: CGFloat = 20
    let header: PaneHeaderView
    private(set) var number = 0
    var onClick: () -> Void = {}
    var onHover: (Bool) -> Void = { _ in }
    private let label = NSTextField.mono("", size: 10, color: Theme.faint, weight: .bold)
    private let name = NSTextField.mono("", size: 10)
    private let dot = NSView()
    // Clips the picture; the thumb itself can't, or it would lose its shadow.
    private let glass = CALayer()
    private let picture = CALayer()
    private var ticks = 0
    var hovered = false { didSet { restyle() } }
    // The big one shown while hovering.
    var isRaised = false { didSet { restyle() } }

    init(header: PaneHeaderView) {
        self.header = header
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.cornerRadius = 8
        layer?.shadowOffset = .zero
        glass.masksToBounds = true
        glass.cornerRadius = 7
        glass.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        glass.backgroundColor = Theme.card.cgColor
        glass.addSublayer(picture)
        layer?.addSublayer(glass)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 2.5
        name.lineBreakMode = .byClipping
        [label, dot, name].forEach(addSubview)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    // Its labels would otherwise be what's under the pointer.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    private var status: PaneStatus? { (header.pane as? TerminalView)?.status }

    func update(number: Int) {
        self.number = number
        label.stringValue = "\(number)"
        // Some programs, like top, don't give their name.
        name.stringValue = header.title.isEmpty ? ((header.pane as? TerminalView)?.pwd as NSString?)?.lastPathComponent ?? "" : header.title
        restyle()
        needsLayout = true
    }

    func refresh() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let page = DragPreview.Tile(header.pane).web {
            // A page can only be pictured, not mirrored.
            if ticks % 20 == 0 { page.takeSnapshot(with: nil) { [picture] image, _ in MainActor.assumeIsolated { picture.contents = image } } }
        } else {
            picture.contents = header.pane.layer?.contents
        }
        CATransaction.commit()
        ticks += 1
    }

    private func restyle() {
        let waiting = status == .waiting
        dot.isHidden = status == nil
        dot.layer?.backgroundColor = status?.color.cgColor
        dot.layer?.pulse(status == .running)
        layer?.borderColor = (hovered || waiting ? Theme.accent : Theme.raisedBorder).cgColor
        layer?.borderWidth = hovered ? 2 : 1
        layer?.shadowColor = (isRaised ? NSColor.black : Theme.accent).cgColor
        layer?.shadowRadius = isRaised ? 24 : 12
        layer?.shadowOpacity = isRaised ? 0.7 : waiting ? 0.5 : 0
        name.textColor = hovered || isRaised ? Theme.text : Theme.muted
    }

    override func layout() {
        super.layout()
        let line = bounds.height - Self.caption
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glass.frame = CGRect(x: 1, y: 1, width: max(0, bounds.width - 2), height: max(0, line - 1))
        // Fills it from the top left, where text starts.
        let pane = header.pane.frame.size
        let scale = max(glass.frame.width / max(pane.width, 1), glass.frame.height / max(pane.height, 1))
        picture.frame = CGRect(x: 0, y: 0, width: pane.width * scale, height: pane.height * scale)
        CATransaction.commit()
        label.sizeToFit()
        name.sizeToFit()
        label.setFrameOrigin(NSPoint(x: 7, y: line + (Self.caption - label.frame.height) / 2))
        dot.frame = NSRect(x: label.frame.maxX + 5, y: line + (Self.caption - 5) / 2, width: 5, height: 5)
        let left = (dot.isHidden ? label : dot).frame.maxX + 5
        name.frame = NSRect(x: left, y: line + (Self.caption - name.frame.height) / 2,
                            width: max(0, bounds.width - left - 5), height: name.frame.height)
    }

    override func mouseEntered(with event: NSEvent) { guard !isRaised else { return }; hovered = true; onHover(true) }
    override func mouseExited(with event: NSEvent) { guard !isRaised else { return }; hovered = false; onHover(false) }
    override func resetCursorRects() { if !isRaised { addCursorRect(bounds, cursor: .pointingHand) } }
    override func mouseDown(with event: NSEvent) { onClick() }
}
