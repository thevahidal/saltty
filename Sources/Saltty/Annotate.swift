import AppKit

enum MarkupTool: CaseIterable { case pick, pen, box, text }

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

// Drawings over a browser page. In pick mode clicks go through to the page.
final class MarkupView: NSView, NSTextFieldDelegate {
    static let colors: [NSColor] = [NSColor(hex: 0xF26B4F), Theme.accent, NSColor(hex: 0x5B9CF2), Theme.done, Theme.text]
    static let widths: [CGFloat] = [2, 4, 7]
    var tool = MarkupTool.pick { didSet { commitText() } }
    var color = MarkupView.colors[0]
    var width = MarkupView.widths[0]
    private(set) var marks: [Mark] = [] { didSet { needsDisplay = true; onChange() } }
    private var undone: [Mark] = []
    private var start: CGPoint?
    private var field: NSTextField?
    var onChange: () -> Void = {}
    var onEscape: () -> Void = {}

    var canUndo: Bool { !marks.isEmpty }
    var canRedo: Bool { !undone.isEmpty }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        tool == .pick ? nil : super.hitTest(point)
    }

    override func cancelOperation(_ sender: Any?) { onEscape() }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let wasEditing = field != nil
        commitText()
        window?.makeFirstResponder(self)
        switch tool {
        case .pick: return
        case .text:
            if !wasEditing { addField(at: point) }
            return
        case .pen: add(Mark(shape: .pen([point]), color: color, width: width))
        case .box: add(Mark(shape: .box(CGRect(origin: point, size: .zero)), color: color, width: width))
        }
        start = point
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, var mark = marks.last else { return }
        let point = convert(event.locationInWindow, from: nil)
        switch mark.shape {
        case .pen(let points): mark.shape = .pen(points + [point])
        case .box:
            mark.shape = .box(CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                                     width: abs(point.x - start.x), height: abs(point.y - start.y)))
        case .text: return
        }
        marks[marks.count - 1] = mark
    }

    override func mouseUp(with event: NSEvent) { start = nil }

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
        field.frame = NSRect(x: point.x - 2, y: point.y - height / 2, width: max(0, bounds.width - point.x), height: height)
        addSubview(field)
        window?.makeFirstResponder(field)
        self.field = field
    }

    func controlTextDidEndEditing(_ notification: Notification) { commitText() }

    func commitText() {
        guard let field else { return }
        self.field = nil
        field.removeFromSuperview()
        guard !field.stringValue.isEmpty else { return }
        let origin = CGPoint(x: field.frame.minX + 2, y: field.frame.minY + 2)
        add(Mark(shape: .text(field.stringValue, origin), color: field.textColor ?? color, width: width))
    }

    override func draw(_ dirtyRect: NSRect) { drawMarks() }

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

    // The page with the marks drawn over it, at screen resolution.
    func png(over page: NSImage) -> Data? {
        commitText()
        let scale = window?.backingScaleFactor ?? 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * scale), pixelsHigh: Int(bounds.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let bitmap = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = bounds.size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let context = bitmap.cgContext
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        page.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        drawMarks()
        return rep.representation(using: .png, properties: [:])
    }
}

// The toolbar at the bottom of a browser pane while marking it up.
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
    var onTool: (MarkupTool) -> Void = { _ in }
    var onSend: () -> Void = {}
    var onClose: () -> Void = {}
    // The opening tag of the picked element, shown as a chip.
    var picked: String? {
        didSet {
            chip.stringValue = picked ?? ""
            chip.isHidden = picked == nil
            superview?.needsLayout = true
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
        let symbols: [MarkupTool: String] = [.pick: "cursorarrow.rays", .pen: "pencil", .box: "rectangle", .text: "textformat"]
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
        send.attributedTitle = NSAttributedString(string: "Add to chat", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: Theme.text,
        ])
        send.toolTip = "Paste a screenshot and the picked element into the agent's terminal"
        chip.lineBreakMode = .byTruncatingTail
        chip.isHidden = true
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
            button.contentTintColor = on ? Theme.accent : Theme.muted
            button.layer?.backgroundColor = on ? Theme.line.cgColor : nil
        }
        for button in [undo, redo, clear, close] { button.contentTintColor = Theme.muted }
        undo.isEnabled = markup.canUndo
        redo.isEnabled = markup.canRedo
        clear.isEnabled = markup.canUndo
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
    }

    private let size: CGFloat = 28
    private let pad: CGFloat = 4

    override var fittingSize: NSSize {
        NSSize(width: layoutViews(dryRun: true), height: size + pad * 2)
    }

    override func layout() {
        super.layout()
        _ = layoutViews(dryRun: false)
    }

    // Returns the width it needs.
    private func layoutViews(dryRun: Bool) -> CGFloat {
        var x = pad
        let place = { (view: NSView, width: CGFloat) in
            if !dryRun { view.frame = NSRect(x: x, y: self.pad, width: width, height: self.size) }
            x += width + 2
        }
        for button in tools.map(\.1) + [colorButton, widthButton, undo, redo, clear] { place(button, size) }
        if !chip.isHidden {
            x += 6
            let width = min(chip.intrinsicContentSize.width, 180)
            if !dryRun {
                chip.frame = NSRect(x: x, y: (size + pad * 2 - chip.intrinsicContentSize.height) / 2,
                                    width: width, height: chip.intrinsicContentSize.height)
            }
            x += width + 2
        }
        x += 6
        place(send, send.intrinsicContentSize.width + 16)
        place(close, size)
        return x - 2 + pad
    }

    @objc private func pickTool(_ sender: NSButton) {
        guard let tool = tools.first(where: { $0.1 === sender })?.0 else { return }
        markup.tool = tool
        refresh()
        onTool(tool)
    }

    @objc private func nextColor() {
        let colors = MarkupView.colors
        markup.color = colors[((colors.firstIndex(of: markup.color) ?? 0) + 1) % colors.count]
        refresh()
    }

    @objc private func nextWidth() {
        let widths = MarkupView.widths
        markup.width = widths[((widths.firstIndex(of: markup.width) ?? 0) + 1) % widths.count]
        refresh()
    }

    @objc private func undoMark() { markup.undo() }
    @objc private func redoMark() { markup.redo() }
    @objc private func clearMarks() { markup.clear() }
    @objc private func sendToChat() { onSend() }
    @objc private func closeBar() { onClose() }
}
