import AppKit

// The keys saltty takes next, shown while it waits.
final class WhichKeyView: NSView {
    private var key = ""
    private var title = ""
    private var hints: [LeaderController.Hint] = []
    private let rowHeight: CGFloat = 26
    // nil until built: rebuilding on every pass dirties the window again, until AppKit throws.
    private var builtSize: NSSize?

    override init(frame: NSRect) {
        super.init(frame: frame)
        stylePanel()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    // Clicks go to the panes underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var preferredHeight: CGFloat {
        let rows = CGFloat((hints.count + 2) / 3)
        return 14 + 20 + 12 + 1 + 10 + rows * rowHeight + 16
    }

    func show(key: String, title: String, hints: [LeaderController.Hint]) {
        self.key = key
        self.title = title
        self.hints = hints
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

        let cap = KeyCap(key, color: Theme.accent)
        cap.setFrameOrigin(NSPoint(x: left, y: 16))
        let name = NSTextField.mono(title, size: 12, color: Theme.text, weight: .medium)
        name.setFrameOrigin(NSPoint(x: cap.frame.maxX + 10, y: 24 - name.frame.height / 2))
        let close = NSTextField.mono("close", size: 12, color: Theme.faint)
        close.setFrameOrigin(NSPoint(x: right - close.frame.width, y: 24 - close.frame.height / 2))
        let esc = KeyCap("esc")
        esc.setFrameOrigin(NSPoint(x: close.frame.minX - 6 - esc.frame.width, y: 16))
        let divider = NSView(frame: NSRect(x: left, y: 46, width: right - left, height: 1))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = Theme.panelLine.cgColor
        [cap, name, close, esc, divider].forEach(addSubview)

        let keys = hints.map { NSTextField.mono($0.key, size: 12.5, color: $0.color, weight: .bold) }
        let keyWidth = max(30, keys.map(\.frame.width).max() ?? 0)
        let columnWidth = (right - left - 2 * 24) / 3
        for (i, hint) in hints.enumerated() {
            let x = left + CGFloat(i % 3) * (columnWidth + 24)
            let midY = 57 + CGFloat(i / 3) * rowHeight + rowHeight / 2
            let key = keys[i]
            key.setFrameOrigin(NSPoint(x: x + keyWidth - key.frame.width, y: midY - key.frame.height / 2))
            let arrow = NSTextField.mono("→", size: 12.5, color: Theme.faint)
            arrow.setFrameOrigin(NSPoint(x: x + keyWidth + 10, y: midY - arrow.frame.height / 2))
            let action = NSTextField.mono(hint.action, size: 12.5, color: hint.action.hasPrefix("+") ? Theme.prefix : Theme.text)
            action.setFrameOrigin(NSPoint(x: arrow.frame.maxX + 10, y: midY - action.frame.height / 2))
            [key, arrow, action].forEach(addSubview)
        }
    }
}

private extension LeaderController.Hint {
    var color: NSColor { action.hasPrefix("+") ? Theme.prefix : Theme.accent }
}

extension NSView {
    func stylePanel() {
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.borderColor = Theme.raisedBorder.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 12
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.6
        layer?.shadowRadius = 32
        layer?.shadowOffset = NSSize(width: 0, height: -24)
    }
}
