import AppKit

struct PaletteRow {
    let title: String
    var detail = ""
    let run: @MainActor () -> Void
}

// A text field over a list of what it finds. ⏎ runs the marked row.
final class PalettePanel: NSView, NSTextFieldDelegate {
    private let field = NSTextField()
    private let find: (String) -> [PaletteRow]
    private var rows: [PaletteRow] = []
    private var selected = 0
    private let rowHeight: CGFloat = 28
    private let limit = 9
    // After the panel is gone, with what to run, if anything.
    var onEnd: ((@MainActor () -> Void)?) -> Void = { _ in }

    init(placeholder: String, find: @escaping (String) -> [PaletteRow]) {
        self.find = find
        super.init(frame: .zero)
        stylePanel()
        field.font = .systemFont(ofSize: 17)
        field.textColor = Theme.text
        field.drawsBackground = false
        field.isBordered = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.placeholderString = placeholder
        field.delegate = self
        addSubview(field)
        search()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    var preferredHeight: CGFloat { 52 + (rows.isEmpty ? 0 : CGFloat(rows.count) * rowHeight + 10) }

    func edit() { window?.makeFirstResponder(field) }

    func step(_ offset: Int) {
        guard !rows.isEmpty else { return }
        selected = (selected + offset + rows.count) % rows.count
        needsDisplay = true
    }

    private func search() {
        rows = Array(find(field.stringValue.trimmingCharacters(in: .whitespaces)).prefix(limit))
        selected = 0
        needsDisplay = true
        superview?.needsLayout = true
    }

    override func layout() {
        super.layout()
        field.frame = NSRect(x: 18, y: 14, width: bounds.width - 36, height: 24)
    }

    override func draw(_ dirtyRect: NSRect) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        for (i, row) in rows.enumerated() {
            let frame = NSRect(x: 8, y: 52 + CGFloat(i) * rowHeight, width: bounds.width - 16, height: rowHeight)
            if i == selected {
                Theme.raisedBorder.setFill()
                NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6).fill()
            }
            let detail = NSAttributedString(string: row.detail, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: Theme.faint, .paragraphStyle: style])
            let width = min(detail.size().width.rounded(.up), frame.width * 0.5)
            detail.draw(in: NSRect(x: frame.maxX - 10 - width, y: frame.midY - detail.size().height / 2, width: width, height: detail.size().height))
            let title = NSAttributedString(string: row.title, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.text, .paragraphStyle: style])
            title.draw(in: NSRect(x: frame.minX + 10, y: frame.midY - title.size().height / 2, width: frame.width - width - 36, height: title.size().height))
        }
    }

    func controlTextDidChange(_ notification: Notification) { search() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(moveUp(_:)): step(-1)
        case #selector(moveDown(_:)): step(1)
        case #selector(cancelOperation(_:)): onEnd(nil)
        case #selector(insertNewline(_:)): if rows.indices.contains(selected) { onEnd(rows[selected].run) }
        default: return false
        }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        let index = Int(((convert(event.locationInWindow, from: nil).y - 52) / rowHeight).rounded(.down))
        if rows.indices.contains(index) { onEnd(rows[index].run) }
    }
}

// Every word must be in the title or detail. Titles that start with the text come first, else the order given.
func paletteMatches(_ rows: [PaletteRow], _ text: String) -> [PaletteRow] {
    let text = text.lowercased()
    let words = text.split(separator: " ")
    let hits = rows.filter { row in
        let all = (row.title + " " + row.detail).lowercased()
        return words.allSatisfy { all.contains($0) }
    }
    return hits.filter { $0.title.lowercased().hasPrefix(text) } + hits.filter { !$0.title.lowercased().hasPrefix(text) }
}

extension WindowView {
    // With their keys, so the palette teaches them.
    private static let commands: [(title: String, keys: String, action: LeaderAction)] = [
        ("Mission control", "⌘ space", .mission), ("New agent task", "⌘ c", .task), ("Review changes", "⌘ v", .review),
        ("Worktrees", "⌘ d", .worktrees), ("Next waiting agent", "⌘ a", .nextWaiting), ("Rewind this tab", "⌘ u", .rewind),
        ("Hints", "⌘ f", .hints), ("Copy mode", "⌘ [", .copyMode), ("New tab", "⌘t", .newTab), ("New window", "⌘n", .newWindow),
        ("Reopen closed", "⌘⇧t", .reopenClosed), ("Rename tab", "⌘ ,", .renameTab), ("Pin tab", "⌘ p", .pinTab), ("Close pane", "⌘w", .close),
        ("Split right", "⌘ s l", .split(.right)), ("Split down", "⌘ s j", .split(.down)), ("Even out panes", "⌘ e e", .layout(.even)),
        ("Panes in a grid", "⌘ e g", .layout(.grid)), ("Main pane large", "⌘ e m", .layout(.main)),
        ("Maximize pane", "⌘ x", .maximize),
    ]

    func startPalette() {
        let all = Self.all.flatMap(\.tabs)
        let names = Dictionary(uniqueKeysWithValues: Self.all.flatMap { view in view.tabs.map { ($0.id, view.name(of: $0)) } })
        var rows = all.map { tab in PaletteRow(title: names[tab.id] ?? "", detail: tab.status.map { "tab, \($0.rawValue)" } ?? "tab") { Self.reveal(tab) } }
        rows += all.filter { $0.paneCount > 1 }.flatMap { tab in
            tab.allPanes.map { pane in
                let title = (pane as? BrowserPane)?.page.label ?? (pane as? TerminalView).flatMap { $0.title ?? $0.processName } ?? "pane"
                return PaletteRow(title: title, detail: "pane in \(names[tab.id] ?? "")") {
                    Self.reveal(tab)
                    if pane.superview === tab { tab.focus(pane) }
                }
            }
        }
        rows += Self.commands.map { command in PaletteRow(title: command.title, detail: command.keys) { [weak self] in self?.run(command.action) } }
        let folders = Set(all.flatMap(\.panes).compactMap(\.pwd)).sorted()
        rows += folders.map(folderRow)
        let profile = panes.allPanes.lazy.compactMap { $0 as? BrowserPane }.first?.profile ?? settings.browserProfile
        show(PalettePanel(placeholder: "go to a tab, pane, command, folder or page") { [weak self] text in
            guard let self, !text.isEmpty else { return rows }
            var found = paletteMatches(rows, text)
            // Any folder can be typed.
            let path = (text as NSString).expandingTildeInPath
            var isFolder: ObjCBool = false
            if path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue, !folders.contains(path) {
                found.insert(folderRow(path), at: 0)
            }
            return Array(found.prefix(6)) + History.of(profile).matches(text, limit: 9 - min(found.count, 6)).compactMap { visit in
                guard let url = URL(string: visit.url) else { return nil }
                return PaletteRow(title: visit.title.isEmpty ? shortAddress(visit.url) : visit.title, detail: shortAddress(visit.url)) { [weak self] in
                    guard let self else { return }
                    let pane = panes.mainPane
                    let hasBrowser = panes.allPanes.contains { $0 is BrowserPane }
                    panes.focus(panes.openBrowser(url, beside: pane, split: hasBrowser ? nil : .right, new: true, profile: profile))
                }
            }
        })
    }

    private func folderRow(_ path: String) -> PaletteRow {
        PaletteRow(title: (path as NSString).lastPathComponent, detail: "new tab in \((path as NSString).abbreviatingWithTildeInPath)") { [weak self] in
            self?.addTab(spec: TabSpec(name: nil, layout: .pane(cwd: path, command: nil)), nextToCurrent: true)
        }
    }

    func show(_ panel: PalettePanel) {
        endPalette()
        panel.onEnd = { [weak self] action in
            // After the key event finishes: the action can close or rebuild anything.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.endPalette()
                    action?()
                }
            }
        }
        addSubview(panel)
        palette = panel
        needsLayout = true
        layoutSubtreeIfNeeded()
        panel.spring(from: panel.frame.insetBy(dx: 16, dy: 6))
        panel.edit()
    }

    func endPalette() {
        guard let panel = palette else { return }
        panel.removeFromSuperview()
        palette = nil
        if !tabs.isEmpty { panes.restoreFocus() }
    }
}
