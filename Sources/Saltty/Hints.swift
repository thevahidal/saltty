import Foundation

// Something worth opening or copying on screen. `row` and `col` count characters from the top left.
struct Target: Equatable {
    enum Kind: Equatable { case url, path(line: Int?), hash }
    let row: Int, col: Int
    let text: String
    let kind: Kind
}

enum Hints {
    private static let url = try! NSRegularExpression(pattern: #"https?://[^\s<>"'`]+"#)
    private static let path = try! NSRegularExpression(
        pattern: #"(?<![\w.~@+/-])(?:(?:[\w.~@+-]*/)+[\w.@+-]+|[\w.@+-]+\.\w+(?=:\d))(?::(\d+)(?::\d+)?)?"#)
    private static let hash = try! NSRegularExpression(pattern: #"\b[0-9a-f]{7,40}\b"#)
    private static let trailing = Set(".,;:!?'\")]}>")

    // Earlier kinds win where matches overlap, so a URL's path isn't found again.
    static func find(in lines: [String]) -> [Target] {
        lines.enumerated().flatMap { row, line in
            var taken: [Range<Int>] = []
            var found: [Target] = []
            for (regex, kind) in [(url, 0), (path, 1), (hash, 2)] {
                for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    guard let range = Range(match.range, in: line) else { continue }
                    var text = String(line[range])
                    while let last = text.last, trailing.contains(last) { text.removeLast() }
                    let col = line.distance(from: line.startIndex, to: range.lowerBound)
                    let cols = col..<col + text.count
                    guard !text.isEmpty, !taken.contains(where: { $0.overlaps(cols) }) else { continue }
                    let target: Target.Kind
                    switch kind {
                    case 0: target = .url
                    case 1:
                        let number = Range(match.range(at: 1), in: line).flatMap { Int(line[$0]) }
                        target = .path(line: number)
                    default:
                        // A hash has both digits and letters, so plain numbers and words like `added` don't count.
                        guard text.contains(where: \.isNumber), text.contains(where: \.isLetter) else { continue }
                        target = .hash
                    }
                    taken.append(cols)
                    found.append(Target(row: row, col: col, text: text, kind: target))
                }
            }
            return found.sorted { $0.col < $1.col }
        }
    }

    // A path target as an absolute path, without its `:line:col`. Nil if it's relative and there's no folder.
    static func resolve(_ text: String, in cwd: String?) -> String? {
        let path = (text.replacingOccurrences(of: #"(:\d+){1,2}$"#, with: "", options: .regularExpression) as NSString)
            .expandingTildeInPath
        if path.hasPrefix("/") { return (path as NSString).standardizingPath }
        guard let cwd else { return nil }
        return ((cwd as NSString).appendingPathComponent(path) as NSString).standardizingPath
    }

    // Typed into a shell, so `$EDITOR` comes from the user's shell config.
    static func editCommand(path: String, line: Int?) -> String {
        let quoted = "'" + path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        return (["${EDITOR:-nvim}"] + [line.map { "+\($0)" }].compactMap { $0 } + [quoted]).joined(separator: " ")
    }

    // Home row first, no pinky `;`. Past one letter's worth, every label has two, so none is a prefix of another.
    static func labels(_ count: Int) -> [String] {
        let keys = "asdfjklghweruio".map(String.init)
        if count <= keys.count { return Array(keys.prefix(count)) }
        return Array(keys.flatMap { a in keys.map { a + $0 } }.prefix(count))
    }
}

// Typing a label across every pane of the tab. A capital letter (⇧) copies instead of opening.
struct HintMode {
    struct Labeled: Equatable { let label: String, target: Target }
    enum Result: Equatable { case stay, exit, pick(pane: Int, Target, copy: Bool) }

    // One list per pane, in pane order.
    let panes: [[Labeled]]
    private(set) var typed = ""
    private var copy = false

    init(targets: [[Target]]) {
        var labels = Hints.labels(targets.joined().count).makeIterator()
        panes = targets.map { $0.compactMap { t in labels.next().map { Labeled(label: $0, target: t) } } }
    }

    var count: Int { panes.joined().count }

    mutating func key(_ key: String) -> Result {
        if key == "\u{1b}" || count == 0 { return .exit }
        let next = typed + key.lowercased()
        for (pane, hints) in panes.enumerated() {
            if let hit = hints.first(where: { $0.label == next }) {
                return .pick(pane: pane, hit.target, copy: copy || key != key.lowercased())
            }
        }
        // A key that matches no label does nothing.
        guard panes.joined().contains(where: { $0.label.hasPrefix(next) }) else { return .stay }
        typed = next
        copy = copy || key != key.lowercased()
        return .stay
    }
}
