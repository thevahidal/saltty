import AppKit

// Mode badge, tab name and pane count on the left; key hints on the right.
final class StatusBar: NSView {
    private let badge = NSView()
    private let badgeLabel = NSTextField.mono("TERM", weight: .bold)
    private let info = NSTextField.mono("")
    private let clock = NSTextField.mono("", color: Theme.accent)
    private let waiting = NSTextField.mono("waiting for key")
    private let hints: [(KeyCap, NSTextField)] = [
        (KeyCap("⌘"), .mono("tap for keys")),
        (KeyCap("⌘t"), .mono("new tab")),
        (KeyCap("⌘1–9"), .mono("tabs")),
    ]
    private let copyHints: [(KeyCap, NSTextField)] = [
        (KeyCap("v"), .mono("select")),
        (KeyCap("y"), .mono("yank")),
        (KeyCap("⇧j ⇧k"), .mono("commands")),
        (KeyCap("o"), .mono("output")),
        (KeyCap("a"), .mono("to agent")),
        (KeyCap("/"), .mono("search")),
        (KeyCap("n"), .mono("next")),
        (KeyCap("esc"), .mono("exit")),
    ]
    private let hintHints: [(KeyCap, NSTextField)] = [
        (KeyCap("label"), .mono("open")),
        (KeyCap("hold label"), .mono("peek")),
        (KeyCap("⇧ label"), .mono("copy")),
        (KeyCap("esc"), .mono("cancel")),
    ]
    private let rewindHints: [(KeyCap, NSTextField)] = [
        (KeyCap("h l"), .mono("step, or drag")),
        (KeyCap("H L"), .mono("jump 10")),
        (KeyCap("0 $"), .mono("first / last")),
        (KeyCap("b"), .mono("branch")),
        (KeyCap("esc"), .mono("back to live")),
    ]
    private let treeHints: [(KeyCap, NSTextField)] = [
        (KeyCap("j k"), .mono("move")),
        (KeyCap("⏎"), .mono("open")),
        (KeyCap("m"), .mono("merge")),
        (KeyCap("x"), .mono("remove")),
        (KeyCap("esc"), .mono("close")),
    ]
    private let missionHints: [(KeyCap, NSTextField)] = [
        (KeyCap("h j k l"), .mono("move")),
        (KeyCap("⏎"), .mono("open")),
        (KeyCap("i"), .mono("answer")),
        (KeyCap("esc"), .mono("back")),
    ]
    // The key hints on show for the current mode.
    private var shown: [(KeyCap, NSTextField)] = []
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
        addSubview(clock)
        for (cap, text) in hints + copyHints + hintHints + treeHints + rewindHints + missionHints {
            addSubview(cap)
            addSubview(text)
        }
        line.wantsLayer = true
        line.layer?.backgroundColor = Theme.line.cgColor
        line.isHidden = Theme.look == .floating
        addSubview(line)
        show(mode: nil, tab: "", panes: 1)
        tick()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            MainActor.assumeIsolated { self.tick() }
        }
    }

    private func tick() {
        let time = Date().formatted(date: .omitted, time: .shortened)
        guard time != clock.stringValue else { return }
        clock.stringValue = time
        needsLayout = true
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    // `mode` is nil in the terminal, `COPY`, `HINT` or `TREE` in those modes, or what saltty is waiting on (`LEADER`, `SPLIT`, `RESIZE`, `MOVE`, `GO`).
    // `detail` replaces the tab info, e.g. copy mode's search.
    func show(mode: String?, tab: String, panes: Int, window: Int? = nil, detail: String? = nil) {
        shown = switch mode {
        case nil: hints
        case "COPY": copyHints
        case "HINT": hintHints
        case "TREE": treeHints
        case "REWIND": rewindHints
        case "ALL TABS": missionHints
        default: []
        }
        badgeLabel.stringValue = mode ?? "TERM"
        badgeLabel.textColor = mode == nil ? Theme.text : Theme.window
        badge.layer?.backgroundColor = (mode == nil ? Theme.raised : Theme.accent).cgColor
        let place = window.map { " · window \($0)" } ?? ""
        info.stringValue = detail ?? "\(tab) · \(panes) \(panes == 1 ? "pane" : "panes")" + place
        info.textColor = detail == nil ? Theme.muted : Theme.text
        waiting.isHidden = mode == nil || !shown.isEmpty
        for (cap, text) in hints + copyHints + hintHints + treeHints + rewindHints + missionHints {
            let hidden = !shown.contains { $0.0 === cap }
            cap.isHidden = hidden
            text.isHidden = hidden
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        line.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        func centerY(_ view: NSView) -> CGFloat { 1 + (height - 1 - view.frame.height) / 2 }

        badgeLabel.sizeToFit()
        let floating = Theme.look == .floating
        badge.layer?.cornerRadius = floating ? 5 : 0
        badge.frame = NSRect(x: floating ? 8 : 0, y: floating ? 2 : 1, width: badgeLabel.frame.width + (floating ? 14 : 20), height: height - (floating ? 5 : 1))
        badgeLabel.setFrameOrigin(NSPoint(x: floating ? 7 : 10, y: (badge.frame.height - badgeLabel.frame.height) / 2))
        info.sizeToFit()
        info.setFrameOrigin(NSPoint(x: badge.frame.maxX + 12, y: centerY(info)))

        clock.sizeToFit()
        clock.setFrameOrigin(NSPoint(x: bounds.width - 10 - clock.frame.width, y: centerY(clock)))
        var right = clock.frame.minX - 16
        waiting.sizeToFit()
        waiting.setFrameOrigin(NSPoint(x: right - waiting.frame.width, y: centerY(waiting)))
        for (cap, text) in shown.reversed() {
            text.sizeToFit()
            text.setFrameOrigin(NSPoint(x: right - text.frame.width, y: centerY(text)))
            cap.setFrameOrigin(NSPoint(x: text.frame.minX - 6 - cap.frame.width, y: centerY(cap)))
            right = cap.frame.minX - 12
        }
    }
}
