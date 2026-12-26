import AppKit
import GhosttyKit

// A finished command: the screen row it was typed on, and that row's text to find it by once rows have moved.
struct CommandBlock: Equatable {
    var row: Int
    let line: String
    let exitCode: Int
}

enum CommandBlocks {
    // Where the commands are now, oldest first. Ones whose row is gone are left out.
    static func locate(_ blocks: [CommandBlock], in lines: [String]) -> [CommandBlock] {
        var found: [CommandBlock] = []
        var before = lines.count
        for var block in blocks.reversed() {
            if block.row >= before || lines[block.row] != block.line {
                guard let row = lines[..<before].lastIndex(of: block.line) else { continue }
                block.row = row
            }
            before = block.row
            found.append(block)
        }
        return found.reversed()
    }

    // The rows a command printed, up to the prompt at `next`. A prompt can be several rows high:
    // rows above `next` that start like the ones above the command are the prompt's.
    static func output(of row: Int, next: Int, line: (Int) -> String) -> Range<Int> {
        var end = max(next, row + 1)
        for up in 1...3 where end - 1 > row && row - up >= 0 {
            let above = line(row - up).prefix(2)
            guard !above.trimmingCharacters(in: .whitespaces).isEmpty, line(next - up).hasPrefix(above) else { break }
            end -= 1
        }
        while end - 1 > row, line(end - 1).trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
        return row + 1..<end
    }
}

extension TerminalView {
    // The cursor's row, counted from the top of the scrollback.
    private var cursorRow: Int? {
        grid.map { max(0, Int(scrollbar.total) - $0.rows) + $0.cursorRow }
    }

    func readRow(_ row: Int) -> String {
        guard let surface, row >= 0 else { return "" }
        let point = { (x: Int) in ghostty_point_s(tag: GHOSTTY_POINT_SCREEN, coord: GHOSTTY_POINT_COORD_EXACT, x: UInt32(x), y: UInt32(row)) }
        var text = ghostty_text_s()
        guard ghostty_surface_read_text(surface, ghostty_selection_s(top_left: point(0), bottom_right: point(columns - 1), rectangle: false), &text) else { return "" }
        defer { ghostty_surface_free_text(surface, &text) }
        let string = String(decoding: UnsafeRawBufferPointer(start: text.text, count: Int(text.text_len)), as: UTF8.self)
        return String(string.reversed().drop { $0 == " " || $0 == "\n" }.reversed())
    }

    // The shell is about to draw its prompt; a moment later the cursor is where the next command goes.
    func promptComing() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated { if let self { self.promptRow = self.cursorRow } }
        }
    }

    func commandFinished(exitCode: Int) {
        if let row = promptRow {
            let line = readRow(row)
            if !line.isEmpty, commands.last?.row != row { commands.append(CommandBlock(row: row, line: line, exitCode: exitCode)) }
            if commands.count > 300 { commands.removeFirst() }
        }
        promptRow = nil
        promptComing()
        superview?.needsLayout = true
    }
}

// A red edge beside what failed commands printed, over one terminal.
final class FailureMarks: PassThroughView {
    private let pane: TerminalView

    init(pane: TerminalView) {
        self.pane = pane
        super.init(frame: pane.frame)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let grid = pane.grid else { return }
        let top = pane.scrollbar.total > 0 ? Int(pane.scrollbar.offset) : 0
        let shown = top..<top + grid.rows
        MarkupView.colors[0].setFill()
        for (i, block) in pane.commands.enumerated() where block.exitCode > 0 {
            guard let next = i + 1 < pane.commands.count ? pane.commands[i + 1].row : pane.promptRow, next > block.row,
                  shown.overlaps(block.row..<next),
                  // Rows move when the pane is cleared or resized, or a program takes the screen.
                  pane.readRow(block.row) == block.line else { continue }
            let rows = (block.row..<CommandBlocks.output(of: block.row, next: next, line: { row in MainActor.assumeIsolated { pane.readRow(row) } }).upperBound).clamped(to: shown)
            NSRect(x: 0, y: grid.origin.y + CGFloat(rows.lowerBound - top) * grid.cell.height, width: 2, height: CGFloat(rows.count) * grid.cell.height).fill()
        }
    }
}
