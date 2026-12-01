import AppKit

// Mode badge, tab name and pane count on the left; key hints on the right.
final class StatusBar: NSView {
    private let badge = NSView()
    private let badgeLabel = NSTextField.mono("TERM", weight: .bold)
    private let info = NSTextField.mono("")
    private let waiting = NSTextField.mono("waiting for key")
    private let hints: [(KeyCap, NSTextField)] = [
        (KeyCap("⌘"), .mono("tap for keys")),
        (KeyCap("⌘t"), .mono("new tab")),
        (KeyCap("⌘1–9"), .mono("tabs")),
    ]
    private let line = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.window.cgColor
        badge.wantsLayer = true
        badge.addSubview(badgeLabel)
        addSubview(badge)
        addSubview(info)
        addSubview(waiting)
        for (cap, text) in hints {
            addSubview(cap)
            addSubview(text)
        }
        line.wantsLayer = true
        line.layer?.backgroundColor = Theme.line.cgColor
        addSubview(line)
        show(mode: nil, tab: "", panes: 1)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    // `mode` is nil in the terminal, or what saltty is waiting on (`LEADER`, `SPLIT`, `GO`).
    func show(mode: String?, tab: String, panes: Int) {
        badgeLabel.stringValue = mode ?? "TERM"
        badgeLabel.textColor = mode == nil ? Theme.text : Theme.window
        badge.layer?.backgroundColor = (mode == nil ? Theme.raised : Theme.accent).cgColor
        info.stringValue = "\(tab) · \(panes) \(panes == 1 ? "pane" : "panes")"
        waiting.isHidden = mode == nil
        for (cap, text) in hints {
            cap.isHidden = mode != nil
            text.isHidden = mode != nil
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        line.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        func centerY(_ view: NSView) -> CGFloat { 1 + (height - 1 - view.frame.height) / 2 }

        badgeLabel.sizeToFit()
        badge.frame = NSRect(x: 0, y: 1, width: badgeLabel.frame.width + 20, height: height - 1)
        badgeLabel.setFrameOrigin(NSPoint(x: 10, y: (badge.frame.height - badgeLabel.frame.height) / 2))
        info.sizeToFit()
        info.setFrameOrigin(NSPoint(x: badge.frame.maxX + 12, y: centerY(info)))

        var right = bounds.width - 10
        waiting.sizeToFit()
        waiting.setFrameOrigin(NSPoint(x: right - waiting.frame.width, y: centerY(waiting)))
        for (cap, text) in hints.reversed() {
            text.sizeToFit()
            text.setFrameOrigin(NSPoint(x: right - text.frame.width, y: centerY(text)))
            cap.setFrameOrigin(NSPoint(x: text.frame.minX - 6 - cap.frame.width, y: centerY(cap)))
            right = cap.frame.minX - 12
        }
    }
}
