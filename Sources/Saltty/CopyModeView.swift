import AppKit

// Copy mode over one pane: an amber outline, selection, search matches, the cursor and a
// position chip, drawn above the terminal.
final class CopyModeView: NSView {
    let pane: TerminalView
    private var mode: CopyMode

    init?(pane: TerminalView) {
        guard let grid = pane.grid, let (lines, top) = pane.readScrollback() else { return nil }
        // Start on the terminal cursor if it's in view, else on the bottom row.
        let cursorRow = lines.count - grid.rows + grid.cursorRow
        let visible = (top..<top + grid.rows).contains(cursorRow)
        mode = CopyMode(
            lines: lines, height: grid.rows, top: top,
            row: visible ? cursorRow : top + grid.rows - 1,
            col: visible ? grid.cursorCol : 0,
            commands: pane.commands, prompt: pane.nextPrompt
        )
        self.pane = pane
        super.init(frame: pane.frame)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isSearching: Bool { mode.typing != nil }

    // Returns false once copy mode ends.
    func key(_ key: String) -> Bool {
        let oldTop = mode.top
        switch mode.key(key) {
        case .exit: return false
        case .yank(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return false
        case .send(let text):
            guard let tab = superview as? PaneContainerView, tab.hasAgent, tab.agentPane !== pane else {
                NSSound.beep()
                break
            }
            // Not submitted: you may want to say something about it first.
            tab.agentPane.paste(text + "\n")
            tab.focus(tab.agentPane)
            return false
        case .stay: break
        }
        if mode.top != oldTop { pane.perform("scroll_to_row:\(mode.top)") }
        needsDisplay = true
        return true
    }

    // For the status bar: the search being typed, or the last one and where the cursor is in it.
    var status: String? {
        if let typing = mode.typing { return "/\(typing)" }
        guard !mode.query.isEmpty else { return nil }
        let count = mode.matches.count
        let place = mode.matchNumber.map { "match \($0) of \(count)" } ?? (count == 0 ? "no matches" : "\(count) matches")
        return "/\(mode.query) · \(place)"
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.accent.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()

        if let grid = pane.grid {
            func cells(_ row: Int, _ from: Int, _ count: Int) -> NSRect {
                NSRect(
                    x: grid.origin.x + CGFloat(from) * grid.cell.width,
                    y: grid.origin.y + CGFloat(row - mode.top) * grid.cell.height,
                    width: CGFloat(count) * grid.cell.width, height: grid.cell.height
                )
            }
            let visible = mode.top..<mode.top + mode.height

            if let (start, end) = mode.selection {
                Theme.accent.withAlphaComponent(0.18).setFill()
                for row in stride(from: max(start.row, visible.lowerBound), through: min(end.row, visible.upperBound - 1), by: 1) {
                    var rect: NSRect
                    if mode.lineSelect {
                        rect = cells(row, 0, 0)
                        rect.origin.x = 0
                        rect.size.width = bounds.width
                    } else {
                        let from = row == start.row ? start.col : 0
                        let to = row == end.row ? end.col + 1 : max(mode.lines[row].count, 1)
                        rect = cells(row, from, max(to - from, 1))
                    }
                    rect.fill()
                }
            }

            let needle = mode.query.count
            for match in mode.matches where visible.contains(match.row) {
                let current = match == mode.cursor
                Theme.accent.withAlphaComponent(current ? 0.6 : 0.3).setFill()
                cells(match.row, match.col, needle).fill()
            }

            Theme.text.withAlphaComponent(0.55).setFill()
            cells(mode.row, mode.col, 1).fill()
        }

        drawChip()
    }

    private func drawChip() {
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let chip = NSMutableAttributedString()
        if let (start, end) = mode.selection {
            let lines = end.row - start.row + 1
            chip.append(NSAttributedString(string: mode.lineSelect ? "V-LINE" : "VISUAL", attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold),
                .foregroundColor: Theme.accent,
            ]))
            chip.append(NSAttributedString(string: "  \(lines) \(lines == 1 ? "line" : "lines") · ", attributes: [
                .font: font, .foregroundColor: Theme.muted,
            ]))
        }
        chip.append(NSAttributedString(string: "\(mode.row + 1)/\(mode.lines.count)", attributes: [
            .font: font, .foregroundColor: Theme.muted,
        ]))
        let size = chip.size()
        let rect = NSRect(x: bounds.maxX - 10 - size.width - 16, y: 8, width: size.width + 16, height: size.height + 6)
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        Theme.raised.setFill()
        path.fill()
        Theme.raisedBorder.setStroke()
        path.stroke()
        chip.draw(at: NSPoint(x: rect.minX + 8, y: rect.minY + 3))
    }
}
