import Foundation

// A cursor over a snapshot of a pane's text, moved with Vim keys.
// Rows count from the top of the scrollback; `top` is the first visible row.
struct CopyMode {
    enum Result { case stay, exit, yank(String), send(String) }
    struct Pos: Comparable {
        var row: Int, col: Int
        static func < (a: Pos, b: Pos) -> Bool { (a.row, a.col) < (b.row, b.col) }
    }

    let lines: [[Character]]
    private let text: [String]
    let height: Int
    private(set) var row: Int
    private(set) var col: Int
    private(set) var top: Int
    private var pendingG = false
    // Where `v` or `V` started.
    private var anchor: Pos?
    private(set) var lineSelect = false
    // Non-nil while typing after `/`.
    private(set) var typing: String?
    private(set) var query = ""
    private(set) var matches: [Pos] = []
    private let commands: [CommandBlock]
    // The prompt after the last command.
    private let prompt: Int

    init(lines: [String], height: Int, top: Int, row: Int, col: Int, commands: [CommandBlock] = [], prompt: Int? = nil) {
        text = lines.isEmpty ? [""] : lines
        self.commands = CommandBlocks.locate(commands, in: text)
        self.prompt = min(prompt ?? text.count, text.count)
        self.lines = text.map { Array($0) }
        self.height = max(1, height)
        self.top = top
        self.row = row
        self.col = col
        clamp()
    }

    var cursor: Pos { Pos(row: row, col: col) }

    var selection: (start: Pos, end: Pos)? {
        anchor.map { (min($0, cursor), max($0, cursor)) }
    }

    // The match under the cursor, counted from 1.
    var matchNumber: Int? {
        matches.firstIndex(of: cursor).map { $0 + 1 }
    }

    mutating func key(_ key: String) -> Result {
        if typing != nil {
            type(key)
            return .stay
        }
        if pendingG {
            pendingG = false
            if key == "g" { row = 0 }
            clamp()
            return .stay
        }
        switch key {
        case "\u{1b}", "q":
            // Like Vim, esc drops a selection before it leaves.
            if anchor == nil { return .exit }
            anchor = nil
        case "h": col -= 1
        case "l": col += 1
        case "j": row += 1
        case "k": row -= 1
        case "0": col = 0
        case "^": col = lines[row].firstIndex { $0 != " " } ?? 0
        case "$": col = lines[row].count - 1
        case "w": wordStart(forward: true)
        case "b": wordStart(forward: false)
        case "e": wordEnd()
        case "g": pendingG = true
        case "G": row = lines.count - 1
        // Half a page, like `less`: saltty has no Ctrl chords.
        case "d": row += height / 2; top += height / 2
        case "u": row -= height / 2; top -= height / 2
        case "v", "V":
            let line = key == "V"
            anchor = anchor != nil && lineSelect == line ? nil : (anchor ?? cursor)
            lineSelect = line
        case "y":
            guard let text = yank() else { break }
            anchor = nil
            return .yank(text)
        case "J": if let next = commands.first(where: { $0.row > row }) { goTo(next.row) }
        case "K": if let last = commands.last(where: { $0.row < row }) { goTo(last.row) }
        case "o":
            guard let output, !output.isEmpty else { break }
            anchor = Pos(row: output.lowerBound, col: 0)
            lineSelect = true
            row = output.upperBound - 1
        case "a":
            guard let text = yank() ?? commandText else { break }
            return .send(text)
        case "/": typing = ""
        case "n": jump(forward: true)
        case "N": jump(forward: false)
        default: break
        }
        clamp()
        return .stay
    }

    private mutating func clamp() {
        row = min(max(row, 0), lines.count - 1)
        col = min(max(col, 0), max(lines[row].count - 1, 0))
        top = min(max(top, row - height + 1), row)
        top = min(max(top, 0), max(lines.count - height, 0))
    }

    // MARK: Commands

    // The command the cursor is on or in the output of.
    private var command: Int? { commands.lastIndex { $0.row <= row } }

    private var output: Range<Int>? {
        guard let i = command else { return nil }
        let next = i + 1 < commands.count ? commands[i + 1].row : prompt
        guard next > commands[i].row else { return nil }
        return CommandBlocks.output(of: commands[i].row, next: next) { text[$0] }
    }

    private var commandText: String? {
        guard let i = command, let output else { return nil }
        return text[commands[i].row..<output.upperBound].joined(separator: "\n")
    }

    // Near the top, so its output shows.
    private mutating func goTo(_ row: Int) {
        (self.row, col) = (row, 0)
        top = row - 2
    }

    // MARK: Yank

    private func yank() -> String? {
        guard let (start, end) = selection else { return nil }
        if lineSelect {
            return text[start.row...end.row].joined(separator: "\n")
        }
        return (start.row...end.row).map { r in
            let line = lines[r]
            let from = r == start.row ? start.col : 0
            let to = r == end.row ? min(end.col + 1, line.count) : line.count
            return from < to ? String(line[from..<to]) : ""
        }.joined(separator: "\n")
    }

    // MARK: Search

    private mutating func type(_ key: String) {
        switch key {
        case "\u{1b}": typing = nil
        case "\r":
            if let typing, !typing.isEmpty { search(typing) }
            typing = nil
        case "\u{7f}": if typing?.isEmpty == false { typing?.removeLast() }
        default:
            if key.unicodeScalars.allSatisfy({ $0.value >= 0x20 }) { typing? += key }
        }
    }

    private mutating func search(_ needle: String) {
        query = needle
        // Smart case: a capital letter makes the search case sensitive.
        let options: String.CompareOptions = needle == needle.lowercased() ? .caseInsensitive : []
        matches = []
        for (r, line) in text.enumerated() {
            var from = line.startIndex
            while let found = line.range(of: needle, options: options, range: from..<line.endIndex) {
                matches.append(Pos(row: r, col: line.distance(from: line.startIndex, to: found.lowerBound)))
                from = line.index(after: found.lowerBound)
            }
        }
        jump(forward: true)
    }

    // Wraps around at either end.
    private mutating func jump(forward: Bool) {
        let next = forward
            ? matches.first { $0 > cursor } ?? matches.first
            : matches.last { $0 < cursor } ?? matches.last
        if let next { (row, col) = (next.row, next.col) }
    }

    // MARK: Words

    // Words are runs of non-blanks (Vim's WORD), so paths and URLs are one word.
    // Each line ends in a virtual blank at `count`, so words never join across lines.
    private func isBlank(_ p: Pos) -> Bool {
        p.col >= lines[p.row].count || lines[p.row][p.col] == " "
    }

    private func next(_ p: Pos) -> Pos? {
        if p.col < lines[p.row].count { return Pos(row: p.row, col: p.col + 1) }
        return p.row + 1 < lines.count ? Pos(row: p.row + 1, col: 0) : nil
    }

    private func prev(_ p: Pos) -> Pos? {
        if p.col > 0 { return Pos(row: p.row, col: p.col - 1) }
        return p.row > 0 ? Pos(row: p.row - 1, col: lines[p.row - 1].count) : nil
    }

    private mutating func wordStart(forward: Bool) {
        let step = forward ? next : prev
        var p = cursor
        if forward {
            while !isBlank(p), let n = step(p) { p = n }
        } else if let n = step(p) {
            p = n
        }
        while isBlank(p) {
            guard let n = step(p) else { return }
            p = n
        }
        if !forward {
            while let n = prev(p), !isBlank(n) { p = n }
        }
        (row, col) = (p.row, p.col)
    }

    private mutating func wordEnd() {
        guard var p = next(cursor) else { return }
        while isBlank(p) {
            guard let n = next(p) else { return }
            p = n
        }
        while let n = next(p), !isBlank(n) { p = n }
        (row, col) = (p.row, p.col)
    }
}
