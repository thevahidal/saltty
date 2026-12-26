import AppKit

// A read-only replay of a tab's snapshots: each pane's saved text in its saved place, and a timeline below.
final class RewindView: NSView {
    enum Result: Equatable { case stay, exit, branch(Snapshot) }

    private let snapshots: [Snapshot]
    private var cursor: RewindCursor
    private var scrubbing = false
    private let timelineHeight: CGFloat = 72
    private let lineHeight: CGFloat = 14

    init?(snapshots: [Snapshot]) {
        guard !snapshots.isEmpty else { return nil }
        self.snapshots = snapshots
        cursor = RewindCursor(count: snapshots.count)
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    // Takes focus from the terminal under it, so keys that pass through don't reach it.
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {}

    var onStep: () -> Void = {}

    override func mouseDown(with event: NSEvent) {
        scrubbing = convert(event.locationInWindow, from: nil).y > bounds.height - timelineHeight
        mouseDragged(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard scrubbing else { return }
        cursor.scrub(to: (convert(event.locationInWindow, from: nil).x - 40) / max(bounds.width - 80, 1))
        needsDisplay = true
        onStep()
    }

    var status: String { rewindLabel(snapshots[cursor.index], index: cursor.index, count: cursor.count) }

    func key(_ key: String) -> Result {
        switch key {
        case "h": cursor.step(-1)
        case "l": cursor.step(1)
        case "H": cursor.step(-10)
        case "L": cursor.step(10)
        case "0": cursor.first()
        case "$": cursor.last()
        case "b": return .branch(snapshots[cursor.index])
        case "\u{1b}", "q": return .exit
        default: break
        }
        needsDisplay = true
        return .stay
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.window.setFill()
        bounds.fill()
        let snapshot = snapshots[cursor.index]
        let area = NSRect(x: 12, y: 12, width: bounds.width - 24, height: bounds.height - timelineHeight - 24)
        let frames = paneFrames(snapshot.tab.layout, in: area, gap: 8)
        for (n, frame) in frames.enumerated() {
            drawPane(snapshot, n, in: frame)
        }
        drawTimeline()
    }

    private func drawPane(_ snapshot: Snapshot, _ n: Int, in frame: NSRect) {
        Theme.panel.setFill()
        frame.fill()
        Theme.panelLine.setStroke()
        NSBezierPath(rect: frame.insetBy(dx: 0.5, dy: 0.5)).stroke()
        let attributes: (NSColor) -> [NSAttributedString.Key: Any] = {
            [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: $0]
        }
        NSString(string: title(of: snapshot, n)).draw(at: NSPoint(x: frame.minX + 10, y: frame.minY + 6), withAttributes: attributes(Theme.muted))
        let body = NSRect(x: frame.minX + 10, y: frame.minY + 26, width: frame.width - 20, height: frame.height - 32)
        guard body.height > lineHeight, n < snapshot.texts.count else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: body).addClip()
        let lines = snapshot.texts[n].split(separator: "\n", omittingEmptySubsequences: false).suffix(Int(body.height / lineHeight))
        for (row, line) in lines.enumerated() {
            NSString(string: String(line)).draw(at: NSPoint(x: body.minX, y: body.minY + CGFloat(row) * lineHeight), withAttributes: attributes(Theme.text))
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func title(of snapshot: Snapshot, _ n: Int) -> String {
        var leaves: [LayoutSpec] = []
        func collect(_ layout: LayoutSpec) {
            if case .split(_, let a, let b) = layout { collect(a); collect(b) } else { leaves.append(layout) }
        }
        collect(snapshot.tab.layout)
        guard n < leaves.count else { return "" }
        switch leaves[n] {
        case .pane(let cwd, _): return cwd.map { ($0 as NSString).lastPathComponent } ?? "~"
        case .browser(let url, _, _, _): return url
        case .split: return ""
        }
    }

    private func drawTimeline() {
        let top = bounds.height - timelineHeight
        let left: CGFloat = 40, width = bounds.width - 80
        let y = top + 22
        Theme.underline.setFill()
        NSRect(x: left, y: y, width: width, height: 2).fill()
        let count = snapshots.count
        for n in 0..<count {
            let x = count == 1 ? left + width / 2 : left + width * CGFloat(n) / CGFloat(count - 1)
            let selected = n == cursor.index
            (selected ? Theme.accent : Theme.faint).setFill()
            let size: CGFloat = selected ? 12 : 6
            NSBezierPath(ovalIn: NSRect(x: x - size / 2, y: y + 1 - size / 2, width: size, height: size)).fill()
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium), .foregroundColor: Theme.text]
        NSString(string: status).draw(at: NSPoint(x: left, y: y + 18), withAttributes: attributes)
    }
}
