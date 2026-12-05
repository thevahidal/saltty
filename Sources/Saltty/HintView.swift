import AppKit

// Hint labels over one pane: each target underlined, with an amber label over its first cells.
final class HintView: NSView {
    let pane: TerminalView
    // Targets in the pane's visible rows.
    let targets: [Target]
    var labeled: [HintMode.Labeled] = [] { didSet { needsDisplay = true } }
    var typed = "" { didSet { needsDisplay = true } }

    init(pane: TerminalView) {
        self.pane = pane
        if let grid = pane.grid, let (lines, top) = pane.readScrollback() {
            let cwd = pane.pwd
            targets = Hints.find(in: Array(lines.dropFirst(top).prefix(grid.rows)), width: pane.columns) {
                Hints.resolve($0, in: cwd).map(FileManager.default.fileExists(atPath:)) ?? false
            }
        } else {
            targets = []
        }
        super.init(frame: pane.frame)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let grid = pane.grid else { return }
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        for hint in labeled where hint.label.hasPrefix(typed) {
            let t = hint.target
            let x = grid.origin.x + CGFloat(t.col) * grid.cell.width
            let y = grid.origin.y + CGFloat(t.row) * grid.cell.height
            Theme.underline.setFill()
            let underline = { (col: Int, row: Int, count: Int) in
                NSRect(x: grid.origin.x + CGFloat(col) * grid.cell.width, y: grid.origin.y + CGFloat(row + 1) * grid.cell.height - 2,
                       width: CGFloat(count) * grid.cell.width, height: 1).fill()
            }
            underline(t.col, t.row, t.text.count - (t.tail?.count ?? 0))
            if let tail = t.tail { underline(tail.col, t.row + 1, tail.count) }

            let label = NSAttributedString(string: hint.label, attributes: [.font: font, .foregroundColor: Theme.window])
            let size = label.size()
            let rect = NSRect(x: x, y: y + 1, width: max(size.width + 6, grid.cell.width), height: grid.cell.height - 2)
            Theme.accent.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            label.draw(at: NSPoint(x: rect.minX + 3, y: rect.midY - size.height / 2))
        }
    }
}
