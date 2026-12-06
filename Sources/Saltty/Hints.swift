import Foundation

// Something worth opening or copying on screen. `row` and `col` count characters from the top left.
struct Target: Equatable {
    enum Kind: Equatable { case url, path(line: Int?), hash }
    let row: Int, col: Int
    let text: String
    let kind: Kind
    // The part of `text` that wrapped onto the next row.
    var tail: Tail? = nil

    struct Tail: Equatable { let col: Int, count: Int }
}

enum Hints {
    private static let url = try! NSRegularExpression(pattern: #"https?://[^\s<>"'`]+"#)
    private static let path = try! NSRegularExpression(
        pattern: #"(?<![\w.~@+/-])(?:(?:[\w.~@+-]*/)+[\w.@+-]+|[\w.@+-]+\.\w+(?=:\d))(?::(\d+)(?::\d+)?)?"#)
    private static let hash = try! NSRegularExpression(pattern: #"\b[0-9a-f]{7,40}\b"#)
    private static let trailing = Set(".,;:!?'\")]}>")

    // A wrapping app may stop a few columns short of the pane's edge.
    private static let margin = 3

    // `width` is the pane's columns. `exists` decides whether a path split over two rows is really one.
    static func find(in lines: [String], width: Int = .max, exists: (String) -> Bool = { _ in false }) -> [Target] {
        var found: [Target] = []
        var carried: Range<Int>?
        for (row, line) in lines.enumerated() {
            var taken = carried.map { [$0] } ?? []
            carried = nil
            let end = line.count
            let next = row + 1 < lines.count ? lines[row + 1] : ""
            let indent = next.prefix { $0 == " " }.count
            var rest = end >= width - margin ? String(next.dropFirst(indent).prefix { $0 != " " }) : ""
            // A number after `file:12` is more likely the next sentence than the rest of the line number.
            if rest.first?.isNumber == true, line.range(of: #":\d+$"#, options: .regularExpression) != nil { rest = "" }
            // A URL can't be checked on disk, so it never takes the next row's word.
            if line.split(separator: " ").last?.contains("://") == true { rest = "" }
            var here: [Target] = []
            // Wrapped targets first, so their first half isn't taken on its own.
            for wrapped in rest.isEmpty ? [false] : [true, false] {
                let string = wrapped ? line + rest : line
                for (regex, kind) in [(url, 0), (path, 1), (hash, 2)] {
                    for match in regex.matches(in: string, range: NSRange(string.startIndex..., in: string)) {
                        guard let range = Range(match.range, in: string) else { continue }
                        var text = String(string[range])
                        while let last = text.last, trailing.contains(last) { text.removeLast() }
                        let col = string.distance(from: string.startIndex, to: range.lowerBound)
                        let cols = col..<col + text.count
                        guard !text.isEmpty, !taken.contains(where: { $0.overlaps(cols) }) else { continue }
                        let target: Target.Kind
                        switch kind {
                        case 0: target = .url
                        case 1:
                            let number = Range(match.range(at: 1), in: string).flatMap { Int(string[$0]) }
                            target = .path(line: number)
                        default:
                            // A hash has both digits and letters, so plain numbers and words like `added` don't count.
                            guard text.contains(where: \.isNumber), text.contains(where: \.isLetter) else { continue }
                            target = .hash
                        }
                        var tail: Target.Tail?
                        if wrapped {
                            guard col < end, cols.upperBound > end else { continue }
                            guard kind == 1, exists(text) else { continue }
                            tail = Target.Tail(col: indent, count: cols.upperBound - end)
                            carried = indent..<indent + cols.upperBound - end
                        }
                        taken.append(cols)
                        here.append(Target(row: row, col: col, text: text, kind: target, tail: tail))
                    }
                }
            }
            found += here.sorted { $0.col < $1.col }
        }
        return found
    }

    // A path target as an absolute path, without its `:line:col`. Nil if it's relative and there's no folder.
    static func resolve(_ text: String, in cwd: String?) -> String? {
        let path = (text.replacingOccurrences(of: #"(:\d+){1,2}$"#, with: "", options: .regularExpression) as NSString)
            .expandingTildeInPath
        if path.hasPrefix("/") { return (path as NSString).standardizingPath }
        guard let cwd else { return nil }
        return ((cwd as NSString).appendingPathComponent(path) as NSString).standardizingPath
    }

    enum Opener: Equatable { case finder, editor, pane, app, reveal }

    // Read as source, though the browser pane can show them too.
    private static let source: Set<String> = ["json", "txt", "log"]

    // Binary documents and archives. Handing any other type to its app could run something.
    private static let harmless: Set<String> = [
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "ods", "odp", "pages", "numbers", "key",
        "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "epub", "psd", "sketch", "mkv", "avi",
    ]

    // What a picked path, with its symlinks resolved, opens in.
    static func opener(for path: String, line: Int?, isFolder: Bool) -> Opener {
        let values = try? URL(filePath: path).resourceValues(forKeys: [.isPackageKey, .isRegularFileKey, .isAliasFileKey])
        let kind = (path as NSString).pathExtension.lowercased()
        let other: Opener = harmless.contains(kind) ? .app : .reveal
        // An app bundle is a folder that launches.
        if isFolder { return values?.isPackage == true ? other : .finder }
        if line != nil { return .editor }
        // Reading a pipe can hang, and an alias opens whatever it points at.
        guard values?.isRegularFile == true, values?.isAliasFile != true else { return .reveal }
        if OpenShim.shows(path), !source.contains(kind) { return .pane }
        return isText(path) ? .editor : other
    }

    // Text has no zero bytes near its start.
    private static func isText(_ path: String) -> Bool {
        guard let file = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? file.close() }
        guard let start = try? file.read(upToCount: 8192) else { return true }
        return !start.contains(0)
    }

    // Typed into a shell, so `$EDITOR` comes from the user's shell config.
    static func editCommand(path: String, line: Int?) -> String {
        (["${EDITOR:-nvim}"] + [line.map { "+\($0)" }].compactMap { $0 } + [shellQuote(path)]).joined(separator: " ")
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
