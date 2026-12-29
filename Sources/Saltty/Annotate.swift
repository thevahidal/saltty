import AppKit

enum MarkupTool: CaseIterable { case pick, pen, box, text, area }

struct Mark {
    enum Shape {
        case pen([CGPoint])
        case box(CGRect)
        case text(String, CGPoint)
    }
    var shape: Shape
    var color: NSColor
    var width: CGFloat
}

// Drawings over a browser page. With no tool, or the pointer, clicks go through to the page.
class MarkupView: NSView, NSTextFieldDelegate {
    static let colors: [NSColor] = [NSColor(hex: 0xF26B4F), Theme.accent, Theme.selected, Theme.done, Theme.text]
    static let widths: [CGFloat] = [2, 4, 7]
    var tool: MarkupTool? {
        didSet {
            commitText()
            window?.invalidateCursorRects(for: self)
        }
    }
    var color = MarkupView.colors[0]
    var width = MarkupView.widths[0]
    private(set) var marks: [Mark] = [] { didSet { needsDisplay = true; onChange() } }
    // The part of the page to send, or nil for all of it.
    private(set) var area: CGRect? { didSet { needsDisplay = true; onChange() } }
    private var undone: [Mark] = []
    private var start: CGPoint?
    private var field: NSTextField?
    var onChange: () -> Void = {}
    var onEscape: () -> Void = {}
    // The page underneath, so it still scrolls while a tool is on.
    weak var page: NSView?
    // The toolbar on top, which keeps its own cursors.
    weak var bar: NSView?

    var canUndo: Bool { !marks.isEmpty }
    var canRedo: Bool { !undone.isEmpty }
    var canClear: Bool { canUndo || area != nil }
    var isDrawing: Bool { tool != nil && tool != .pick }

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Marks scrolled out of the page must not paint over the toolbar or other panes.
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override func scrollWheel(with event: NSEvent) { page?.scrollWheel(with: event) }

    override func resetCursorRects() {
        guard isDrawing else { return }
        let cursor: NSCursor = tool == .text ? .iBeam : .crosshair
        let hole = bar.map { $0.isHidden ? .zero : convert($0.bounds, from: $0).intersection(bounds) } ?? .zero
        guard !hole.isEmpty else { return addCursorRect(bounds, cursor: cursor) }
        // Overlapping cursor rects have no set winner, so go around the toolbar.
        addCursorRect(CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: hole.minY - bounds.minY), cursor: cursor)
        addCursorRect(CGRect(x: bounds.minX, y: hole.maxY, width: bounds.width, height: bounds.maxY - hole.maxY), cursor: cursor)
        addCursorRect(CGRect(x: bounds.minX, y: hole.minY, width: hole.minX - bounds.minX, height: hole.height), cursor: cursor)
        addCursorRect(CGRect(x: hole.maxX, y: hole.minY, width: bounds.maxX - hole.maxX, height: hole.height), cursor: cursor)
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isDrawing ? super.hitTest(point) : nil
    }

    override func cancelOperation(_ sender: Any?) { onEscape() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape() } else { super.keyDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let wasEditing = field != nil
        commitText()
        window?.makeFirstResponder(self)
        switch tool {
        case .pick, nil: return
        case .text:
            if !wasEditing { addField(at: point) }
            return
        case .pen: add(Mark(shape: .pen([point]), color: color, width: width))
        case .box: add(Mark(shape: .box(CGRect(origin: point, size: .zero)), color: color, width: width))
        case .area: area = CGRect(origin: point, size: .zero)
        }
        start = point
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = convert(event.locationInWindow, from: nil)
        let dragged = CGRect(x: min(start.x, point.x), y: min(start.y, point.y), width: abs(point.x - start.x), height: abs(point.y - start.y))
        if tool == .area { return area = dragged }
        guard var mark = marks.last else { return }
        switch mark.shape {
        case .pen(let points): mark.shape = .pen(points + [point])
        case .box: mark.shape = .box(dragged)
        case .text: return
        }
        marks[marks.count - 1] = mark
    }

    override func mouseUp(with event: NSEvent) {
        start = nil
        // A click without a drag drops the area.
        if let area, area.width < 4 || area.height < 4 { self.area = nil }
    }

    private func add(_ mark: Mark) {
        marks.append(mark)
        undone = []
    }

    func undo() {
        commitText()
        if let mark = marks.popLast() { undone.append(mark) }
    }

    func redo() {
        if let mark = undone.popLast() { marks.append(mark) }
    }

    func clear() {
        commitText()
        undone = []
        area = nil
        marks = []
    }

    private static func font(_ width: CGFloat) -> NSFont { .systemFont(ofSize: 10 + width * 2, weight: .medium) }

    private func addField(at point: CGPoint) {
        let font = Self.font(width)
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = font
        field.textColor = color
        field.delegate = self
        let height = ceil(font.ascender - font.descender + font.leading) + 4
        field.frame = NSRect(x: point.x - 2, y: point.y - height / 2, width: max(0, bounds.maxX - point.x), height: height)
        addSubview(field)
        window?.makeFirstResponder(field)
        self.field = field
    }

    func controlTextDidEndEditing(_ notification: Notification) { commitText() }

    // `⏎` keeps the text and `esc` drops only it; both leave the keyboard here.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(cancelOperation(_:)) {
            let dropped = field
            field = nil
            dropped?.removeFromSuperview()
        } else if selector == #selector(insertNewline(_:)) {
            commitText()
        } else {
            return false
        }
        window?.makeFirstResponder(self)
        return true
    }

    func commitText() {
        guard let field else { return }
        self.field = nil
        field.removeFromSuperview()
        guard !field.stringValue.isEmpty else { return }
        let origin = CGPoint(x: field.frame.minX + 2, y: field.frame.minY + 2)
        add(Mark(shape: .text(field.stringValue, origin), color: field.textColor ?? color, width: width))
    }

    override func draw(_ dirtyRect: NSRect) {
        drawMarks()
        guard let area else { return }
        let path = NSBezierPath(rect: area)
        path.lineWidth = 1.5
        path.setLineDash([6, 4], count: 2, phase: 0)
        Theme.selected.set()
        path.stroke()
    }

    private func drawMarks() {
        for mark in marks {
            mark.color.set()
            switch mark.shape {
            case .pen(let points):
                let path = NSBezierPath()
                path.lineWidth = mark.width
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.move(to: points[0])
                points.dropFirst().forEach(path.line(to:))
                path.stroke()
            case .box(let rect):
                let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
                path.lineWidth = mark.width
                path.stroke()
            case .text(let text, let point):
                (text as NSString).draw(at: point, withAttributes: [.font: Self.font(mark.width), .foregroundColor: mark.color])
            }
        }
    }

    // The page, or its picked area, with the marks drawn over it, at screen resolution.
    func png(over page: NSImage) -> Data? {
        commitText()
        let scale = window?.backingScaleFactor ?? 2
        let visible = area?.intersection(bounds) ?? bounds
        // An area scrolled out of sight sends the whole page.
        let frame = visible.isEmpty ? bounds : visible
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(frame.width * scale), pixelsHigh: Int(frame.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let bitmap = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = frame.size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let context = bitmap.cgContext
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: frame.height)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -frame.minX, y: -frame.minY)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        page.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        drawMarks()
        return rep.representation(using: .png, properties: [:])
    }
}

// The toolbar floating over a browser page. Controls show only once they have something to act on.
final class AnnotateBar: NSView {
    private let markup: MarkupView
    private var tools: [(MarkupTool, NSButton)] = []
    private let colorButton = AnnotateBar.button(nil)
    private let widthButton = AnnotateBar.button(nil)
    private let undo = AnnotateBar.button("arrow.uturn.backward")
    private let redo = AnnotateBar.button("arrow.uturn.forward")
    private let clear = AnnotateBar.button("trash")
    private let chip = NSTextField.mono("", color: Theme.muted)
    private let send = NSButton(title: "", target: nil, action: nil)
    private let close = AnnotateBar.button("xmark")
    var onTool: (MarkupTool?) -> Void = { _ in }
    var onSend: () -> Void = {}
    var onClose: () -> Void = {}
    var maxWidth = CGFloat.greatestFiniteMagnitude { didSet { needsLayout = true } }
    // The opening tag of the picked element, shown as a chip.
    var picked: String? {
        didSet {
            chip.stringValue = picked ?? ""
            refresh()
        }
    }

    init(markup: MarkupView) {
        self.markup = markup
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.raised.cgColor
        layer?.borderColor = Theme.raisedBorder.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 10
        let symbols: [MarkupTool: String] = [.pick: "cursorarrow", .pen: "pencil", .box: "rectangle", .text: "textformat", .area: "crop"]
        tools = MarkupTool.allCases.map { ($0, Self.button(symbols[$0])) }
        for (_, button) in tools { button.action = #selector(pickTool(_:)) }
        colorButton.action = #selector(nextColor)
        widthButton.action = #selector(nextWidth)
        undo.action = #selector(undoMark)
        redo.action = #selector(redoMark)
        clear.action = #selector(clearMarks)
        close.action = #selector(closeBar)
        send.action = #selector(sendToChat)
        send.isBordered = false
        send.wantsLayer = true
        send.layer?.backgroundColor = Theme.line.cgColor
        send.layer?.cornerRadius = 6
        send.image = NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: "Add to chat")
        send.contentTintColor = Theme.text
        send.attributedTitle = NSAttributedString(string: "Add to chat", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: Theme.text,
        ])
        send.toolTip = "Paste a screenshot and the picked element into the agent's terminal"
        chip.lineBreakMode = .byTruncatingTail
        for view in buttons + [chip, send] {
            (view as? NSButton)?.target = self
            addSubview(view)
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    private var buttons: [NSButton] { tools.map(\.1) + [colorButton, widthButton, undo, redo, clear, close] }

    private static func button(_ symbol: String?) -> NSButton {
        let image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) } ?? NSImage()
        let button = NSButton(image: image, target: nil, action: nil)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        return button
    }

    // Updates selection, color, width and undo state.
    func refresh() {
        for (tool, button) in tools {
            let on = tool == markup.tool
            button.contentTintColor = on ? Theme.selected : Theme.muted
            button.layer?.backgroundColor = on ? Theme.selected.withAlphaComponent(0.18).cgColor : nil
        }
        for button in [undo, redo, clear, close] { button.contentTintColor = Theme.muted }
        undo.isEnabled = markup.canUndo
        redo.isEnabled = markup.canRedo
        clear.isEnabled = markup.canClear
        let color = markup.color, width = markup.width
        colorButton.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        widthButton.image = NSImage(size: NSSize(width: 16, height: 14), flipped: false) { rect in
            Theme.muted.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: (rect.height - width) / 2, width: rect.width, height: width),
                         xRadius: width / 2, yRadius: width / 2).fill()
            return true
        }
        needsLayout = true
        superview?.needsLayout = true
    }

    override func resetCursorRects() {
        for case let button as NSButton in subviews where !button.isHidden {
            addCursorRect(button.frame, cursor: .pointingHand)
        }
    }

    private let size: CGFloat = 28
    private let pad: CGFloat = 4

    override var fittingSize: NSSize {
        let (views, compact) = arrangement
        return NSSize(width: width(of: views, compact: compact), height: size + pad * 2)
    }

    // What the current state calls for, left to right.
    private var wanted: [NSView] {
        var views: [NSView] = tools.map(\.1)
        if markup.isDrawing, markup.tool != .area { views += [colorButton, widthButton] }
        if markup.canUndo || markup.canRedo { views += [undo, redo] }
        if markup.canClear || markup.canRedo { views.append(clear) }
        if picked != nil { views.append(chip) }
        if markup.isDrawing || markup.canClear || picked != nil { views.append(send) }
        return views + [close]
    }

    // A narrow pane loses the extras, then "Add to chat" becomes an icon, then the tools go.
    private var arrangement: (views: [NSView], compact: Bool) {
        var views = wanted, compact = false
        func drop(_ view: NSView) {
            if width(of: views, compact: compact) > maxWidth { views.removeAll { $0 === view } }
        }
        [chip, redo, undo, clear, widthButton, colorButton].forEach(drop)
        compact = width(of: views, compact: false) > maxWidth
        tools.reversed().forEach { drop($0.1) }
        return (views, compact)
    }

    private func itemWidth(_ view: NSView, compact: Bool) -> CGFloat {
        if view === chip { return min(chip.intrinsicContentSize.width, 180) }
        if view === send, !compact { return send.attributedTitle.size().width + 24 }
        return size
    }

    private func gap(before view: NSView, compact: Bool) -> CGFloat {
        !compact && (view === chip || view === send) ? 6 : 0
    }

    private func width(of views: [NSView], compact: Bool) -> CGFloat {
        views.reduce(pad * 2 - 2) { $0 + gap(before: $1, compact: compact) + itemWidth($1, compact: compact) + 2 }
    }

    override func layout() {
        super.layout()
        let (views, compact) = arrangement
        send.imagePosition = compact ? .imageOnly : .noImage
        for view in subviews { view.isHidden = !views.contains(view) }
        var x = pad
        for view in views {
            x += gap(before: view, compact: compact)
            let height = view === chip ? chip.intrinsicContentSize.height : size
            view.frame = NSRect(x: x, y: (size + pad * 2 - height) / 2, width: itemWidth(view, compact: compact), height: height)
            x += itemWidth(view, compact: compact) + 2
        }
    }

    @objc private func pickTool(_ sender: NSButton) {
        guard let tool = tools.first(where: { $0.1 === sender })?.0 else { return }
        choose(tool)
    }

    // Choosing the tool in hand puts it down.
    func choose(_ tool: MarkupTool) {
        markup.tool = markup.tool == tool ? nil : tool
        refresh()
        onTool(markup.tool)
    }

    @objc func nextColor() {
        let colors = MarkupView.colors
        markup.color = colors[((colors.firstIndex(of: markup.color) ?? 0) + 1) % colors.count]
        refresh()
    }

    @objc func nextWidth() {
        let widths = MarkupView.widths
        markup.width = widths[((widths.firstIndex(of: markup.width) ?? 0) + 1) % widths.count]
        refresh()
    }

    @objc func undoMark() { markup.undo() }
    @objc func redoMark() { markup.redo() }
    @objc func clearMarks() { markup.clear() }
    @objc func sendToChat() { onSend() }
    @objc private func closeBar() { onClose() }
}
