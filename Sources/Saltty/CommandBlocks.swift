import AppKit
import GhosttyKit

// A finished command: the screen row it was typed on, and that row's text to find it by once rows have moved.
struct CommandBlock: Equatable {
    var row: Int
    let line: String
    let exitCode: Int
    // The three rows over it, nearest first, which may be the rest of its prompt.
    var above: [String] = []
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
    static func output(of row: Int, next: Int, above: [String]? = nil, line: (Int) -> String) -> Range<Int> {
        var end = max(next, row + 1)
        let above = above ?? (1...3).map { row >= $0 ? line(row - $0) : "" }
        for (up, text) in zip(1..., above) where end - 1 > row {
            let above = text.prefix(2)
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
        grid.map { liveTop + $0.cursorRow }
    }

    private var liveTop: Int { max(0, Int(scrollbar.total) - (grid?.rows ?? 0)) }

    // Nil when it's neither on the live screen nor scrolled into view: libghostty reads no other row by number.
    func readRow(_ row: Int) -> String? {
        guard let surface, let grid else { return nil }
        let offset = Int(scrollbar.offset)
        let (tag, y) = row >= liveTop ? (GHOSTTY_POINT_ACTIVE, row - liveTop) : (GHOSTTY_POINT_VIEWPORT, row - offset)
        guard (0..<grid.rows).contains(y) else { return nil }
        let point = { (x: Int) in ghostty_point_s(tag: tag, coord: GHOSTTY_POINT_COORD_EXACT, x: UInt32(x), y: UInt32(y)) }
        var text = ghostty_text_s()
        guard ghostty_surface_read_text(surface, ghostty_selection_s(top_left: point(0), bottom_right: point(columns - 1), rectangle: false), &text) else { return nil }
        defer { ghostty_surface_free_text(surface, &text) }
        let string = String(decoding: UnsafeRawBufferPointer(start: text.text, count: Int(text.text_len)), as: UTF8.self)
        return String(string.reversed().drop { $0 == " " || $0 == "\n" }.reversed())
    }

    // The prompt after the last finished command.
    var nextPrompt: Int? { entered?.row ?? (isAtShell ? cursorRow : nil) }

    // ⏎ is about to run what's on the cursor's row.
    func commandEntered() {
        // Typed ahead, it runs on a row that isn't there yet.
        guard isAtShell, Date().timeIntervalSince(lastEntry) > 0.2, let row = cursorRow else { return }
        entered = CommandBlock(row: row, line: readRow(row) ?? "", exitCode: 0, above: (1...3).map { readRow(row - $0) ?? "" })
        lastEntry = Date()
    }

    // Once, after a resize settles: it reads the whole scrollback.
    func findCommands() {
        commandColumns = columns
        guard !commands.isEmpty, !isFinding else { return }
        isFinding = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isFinding = false
                self.commands = CommandBlocks.locate(self.commands, in: self.readScreen())
                self.failureMarks?.needsDisplay = true
            }
        }
    }

    func commandFinished(exitCode: Int) {
        if let entered {
            let row = entered.row, start = entered.line
            // Read again: the shell takes away suggestions and right prompts. If it's something else, the rows moved.
            let line = readRow(row) ?? { $0.indices.contains(row) ? $0[row] : "" }(readScreen())
            if !line.isEmpty, !start.isEmpty, line.hasPrefix(start) || start.hasPrefix(line) { commands.append(CommandBlock(row: row, line: line, exitCode: exitCode, above: entered.above)) }
            if commands.count > 300 { commands.removeFirst() }
        }
        entered = nil
        lastEntry = Date()
        superview?.needsLayout = true
        // The marks end at the next prompt, which can take a while to draw.
        for delay in [0.3, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated { self?.failureMarks?.needsDisplay = true }
            }
        }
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
            guard let next = i + 1 < pane.commands.count ? pane.commands[i + 1].row : pane.nextPrompt, next > block.row,
                  shown.overlaps(block.row..<next),
                  // Rows move when the pane is cleared or resized, or a program takes the screen.
                  pane.readRow(block.row).map({ $0 == block.line }) ?? true else { continue }
            let rows = (block.row..<CommandBlocks.output(of: block.row, next: next, above: block.above, line: { row in MainActor.assumeIsolated { pane.readRow(row) ?? "" } }).upperBound).clamped(to: shown)
            NSRect(x: 0, y: grid.origin.y + CGFloat(rows.lowerBound - top) * grid.cell.height, width: 2, height: CGFloat(rows.count) * grid.cell.height).fill()
        }
    }
}
