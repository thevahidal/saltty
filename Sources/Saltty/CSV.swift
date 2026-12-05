import Foundation

// A CSV or TSV file. Keeps the delimiter, line ending, BOM and final newline for saving.
struct CSV {
    var rows: [[String]] = []
    let delimiter: Unicode.Scalar
    let newline: String
    let bom: Bool
    let finalNewline: Bool

    init(_ text: String, delimiter: Unicode.Scalar) {
        self.delimiter = delimiter
        bom = text.unicodeScalars.first == "\u{FEFF}"
        newline = text.contains("\r\n") ? "\r\n" : "\n"
        finalNewline = text.unicodeScalars.last == "\n"

        // Scalars, not Characters: Swift reads "\r\n" as one Character.
        var scalars = Array(text.unicodeScalars.dropFirst(bom ? 1 : 0))[...]
        var row: [String] = [], field = "", quoted = false, started = false
        while let scalar = scalars.popFirst() {
            if quoted {
                if scalar != "\"" {
                    field.unicodeScalars.append(scalar)
                } else if scalars.first == "\"" {
                    field.unicodeScalars.append(scalars.removeFirst())
                } else {
                    quoted = false
                }
                continue
            }
            started = true
            switch scalar {
            case "\"" where field.isEmpty: quoted = true
            case delimiter:
                row.append(field)
                field = ""
            case "\r" where scalars.first == "\n": break
            case "\n":
                rows.append(row + [field])
                (row, field, started) = ([], "", false)
            default: field.unicodeScalars.append(scalar)
            }
        }
        if started { rows.append(row + [field]) }
    }

    var text: String {
        let separator = String(delimiter)
        let lines = rows.map { row in
            row.map { field in
                let quote = field.unicodeScalars.contains { $0 == delimiter || $0 == "\"" || $0 == "\n" || $0 == "\r" }
                return quote ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : field
            }.joined(separator: separator)
        }
        return (bom ? "\u{FEFF}" : "") + lines.joined(separator: newline) + (finalNewline ? newline : "")
    }
}
