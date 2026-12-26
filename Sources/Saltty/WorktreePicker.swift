import AppKit

struct WorktreeRow {
    let worktree: Worktree
    let tabs: [PaneContainerView]
    var status: PaneStatus? { tabs.compactMap { $0.status }.max { $0.urgency < $1.urgency } }
}

// A list of the repo's worktrees; the window feeds it rows and acts on what it returns.
final class WorktreePicker: NSView {
    enum Result { case stay, close, open(WorktreeRow), remove(WorktreeRow), merge(WorktreeRow) }

    private(set) var rows: [WorktreeRow] = []
    private var selected = 0
    private let rowHeight: CGFloat = 26
    // nil until built: rebuilding on every pass dirties the window again, until AppKit throws.
    private var builtSize: NSSize?
    var message: String? { didSet { rebuild() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        stylePanel()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var preferredHeight: CGFloat { 14 + 20 + 12 + 1 + 10 + CGFloat(max(rows.count, 1)) * rowHeight + 16 }

    func show(_ rows: [WorktreeRow]) {
        self.rows = rows
        selected = min(selected, max(rows.count - 1, 0))
        rebuild()
    }

    func key(_ key: String) -> Result {
        message = nil
        rebuild()
        let row = rows.indices.contains(selected) ? rows[selected] : nil
        switch key {
        case "j": selected = min(selected + 1, rows.count - 1)
        case "k": selected = max(selected - 1, 0)
        case "\r": return row.map(Result.open) ?? .stay
        case "x": return row.map(Result.remove) ?? .stay
        case "m": return row.map(Result.merge) ?? .stay
        case "\u{1b}": return .close
        default:
            if let n = Int(key), rows.indices.contains(n - 1) { return .open(rows[n - 1]) }
        }
        return .stay
    }

    private func rebuild() {
        builtSize = nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard builtSize != bounds.size else { return }
        builtSize = bounds.size
        subviews.forEach { $0.removeFromSuperview() }
        let left: CGFloat = 18
        let right = bounds.width - 18

        let cap = KeyCap("⌘ d", color: Theme.accent)
        cap.setFrameOrigin(NSPoint(x: left, y: 16))
        let name = NSTextField.mono("worktrees", size: 12, color: Theme.text, weight: .medium)
        name.setFrameOrigin(NSPoint(x: cap.frame.maxX + 10, y: 24 - name.frame.height / 2))
        let note = NSTextField.mono(message ?? "", size: 12, color: Theme.accent)
        note.setFrameOrigin(NSPoint(x: right - note.frame.width, y: 24 - note.frame.height / 2))
        let divider = NSView(frame: NSRect(x: left, y: 46, width: right - left, height: 1))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = Theme.panelLine.cgColor
        [cap, name, note, divider].forEach(addSubview)

        if rows.isEmpty {
            let loading = NSTextField.mono("loading…", size: 12.5, color: Theme.faint)
            loading.setFrameOrigin(NSPoint(x: left, y: 57 + rowHeight / 2 - loading.frame.height / 2))
            addSubview(loading)
        }
        for (i, row) in rows.enumerated() {
            let top = 57 + CGFloat(i) * rowHeight
            let midY = top + rowHeight / 2
            if i == selected {
                let highlight = NSView(frame: NSRect(x: left - 8, y: top, width: right - left + 16, height: rowHeight))
                highlight.wantsLayer = true
                highlight.layer?.backgroundColor = Theme.raised.cgColor
                highlight.layer?.cornerRadius = 6
                addSubview(highlight)
            }
            func place(_ label: NSTextField, x: CGFloat) -> CGFloat {
                label.setFrameOrigin(NSPoint(x: x, y: midY - label.frame.height / 2))
                addSubview(label)
                return label.frame.maxX
            }
            _ = place(.mono("\(i + 1)", size: 12.5, color: Theme.faint), x: left)
            if let status = row.status {
                let dot = NSView(frame: NSRect(x: left + 24, y: midY - 3, width: 6, height: 6))
                dot.wantsLayer = true
                dot.layer?.cornerRadius = 3
                dot.layer?.backgroundColor = status.color.cgColor
                addSubview(dot)
            }
            var x = place(.mono(row.worktree.branch ?? "(detached)", size: 12.5, color: Theme.text, weight: .bold), x: left + 42)
            if row.worktree.dirty { x = place(.mono("dirty", size: 11, color: Theme.accent), x: x + 12) }
            if row.worktree.stale { x = place(.mono("stale", size: 11, color: Theme.prefix), x: x + 12) }
            let tab = NSTextField.mono(row.tabs.first.map { _ in "open" } ?? "", size: 12, color: Theme.muted)
            _ = place(tab, x: right - tab.frame.width)
        }
    }
}
