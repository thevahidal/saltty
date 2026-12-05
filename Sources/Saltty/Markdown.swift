import Foundation

// Markdown to HTML with Foundation's parser. Raw HTML in the file is shown as text, never run.
enum Markdown {
    static func html(_ text: String, folder: URL) -> String {
        guard let parsed = try? AttributedString(markdown: text) else { return "<pre>\(escape(text))</pre>" }
        var html = ""
        // The blocks still open, outermost first.
        var open: [(id: Int, close: String)] = []
        for run in parsed.runs {
            let blocks = Array((run.presentationIntent?.components ?? []).reversed())
            var shared = 0
            while shared < min(open.count, blocks.count), open[shared].id == blocks[shared].identity { shared += 1 }
            while open.count > shared { html += open.removeLast().close }
            for block in blocks.dropFirst(shared) {
                let (start, end) = tags(block.kind)
                html += start
                open.append((block.identity, end))
            }
            html += inline(run, String(parsed[run.range].characters), folder: folder)
        }
        while let block = open.popLast() { html += block.close }
        return html
    }

    private static func tags(_ kind: PresentationIntent.Kind) -> (String, String) {
        func tag(_ name: String) -> (String, String) { ("<\(name)>", "</\(name)>") }
        return switch kind {
        case .paragraph: tag("p")
        case .header(let level): tag("h\(level)")
        case .orderedList: tag("ol")
        case .unorderedList: tag("ul")
        case .listItem: tag("li")
        case .codeBlock: ("<pre><code>", "</code></pre>")
        case .blockQuote: tag("blockquote")
        case .thematicBreak: ("<hr>", "")
        case .table: tag("table")
        case .tableHeaderRow, .tableRow: tag("tr")
        case .tableCell: tag("td")
        @unknown default: ("", "")
        }
    }

    private static func inline(_ run: AttributedString.Runs.Run, _ text: String, folder: URL) -> String {
        let intent = run.inlinePresentationIntent ?? []
        // A rule has no text of its own.
        if run.presentationIntent?.components.first?.kind == .thematicBreak { return "" }
        if let image = run.imageURL {
            return "<img src=\"\(escape(source(image, folder: folder)))\" alt=\"\(escape(text))\">"
        }
        var html = intent.contains(.lineBreak) ? "<br>" : escape(intent.contains(.softBreak) ? " " : text)
        if intent.contains(.code) { html = "<code>\(html)</code>" }
        if intent.contains(.emphasized) { html = "<em>\(html)</em>" }
        if intent.contains(.stronglyEmphasized) { html = "<strong>\(html)</strong>" }
        if intent.contains(.strikethrough) { html = "<del>\(html)</del>" }
        if let link = run.link { html = "<a href=\"\(escape(link.absoluteString))\">\(html)</a>" }
        return html
    }

    // The page can't read files, so a local image goes in as data.
    private static func source(_ url: URL, folder: URL) -> String {
        guard url.scheme == nil else { return url.absoluteString }
        let file = folder.appending(path: url.path(percentEncoded: false))
        guard let data = try? Data(contentsOf: file) else { return url.absoluteString }
        let kind = file.pathExtension.lowercased()
        let type = kind == "svg" ? "svg+xml" : kind == "jpg" ? "jpeg" : kind
        return "data:image/\(type);base64,\(data.base64EncodedString())"
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
