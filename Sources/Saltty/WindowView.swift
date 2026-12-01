import AppKit

// The window's content: the top bar, then the panes under it.
final class WindowView: NSView {
    private let bar = TopBar()
    let panes: PaneContainerView

    init(panes: PaneContainerView) {
        self.panes = panes
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        addSubview(panes)
        addSubview(bar)
        panes.onChange = { [weak self] in self?.refreshBar() }
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        // Match the title bar height, so the window buttons sit centered in our bar.
        let barHeight = window.map { $0.frame.height - $0.contentLayoutRect.height } ?? 36
        bar.leftInset = (window?.standardWindowButton(.zoomButton)?.frame.maxX ?? 64) + 14
        bar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        panes.frame = NSRect(x: 0, y: barHeight, width: bounds.width, height: bounds.height - barHeight)
    }

    private func refreshBar() {
        let dir = (panes.focused ?? panes.firstPane).pwd
        bar.show(
            name: dir.map { ($0 as NSString).lastPathComponent } ?? "~",
            cwd: dir.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? ""
        )
    }
}

// Workspace tab on the left, the focused pane's cwd on the right.
final class TopBar: NSView {
    private let tab = NSView()
    private let number = NSTextField(labelWithString: "1")
    private let name = NSTextField(labelWithString: "~")
    private let cwd = NSTextField(labelWithString: "")
    private let line = NSView()
    var leftInset: CGFloat = 78 { didSet { needsLayout = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.window.cgColor

        tab.wantsLayer = true
        tab.layer?.backgroundColor = Theme.raised.cgColor
        tab.layer?.borderColor = Theme.raisedBorder.cgColor
        tab.layer?.borderWidth = 1
        tab.layer?.cornerRadius = 6
        number.font = .monospacedSystemFont(ofSize: 11, weight: .bold)
        number.textColor = Theme.accent
        name.font = .systemFont(ofSize: 12, weight: .medium)
        name.textColor = Theme.text
        tab.addSubview(number)
        tab.addSubview(name)
        addSubview(tab)

        cwd.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        cwd.textColor = Theme.muted
        cwd.lineBreakMode = .byTruncatingHead
        addSubview(cwd)

        line.wantsLayer = true
        line.layer?.backgroundColor = Theme.line.cgColor
        addSubview(line)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    func show(name: String, cwd: String) {
        self.name.stringValue = name
        self.cwd.stringValue = cwd
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        number.sizeToFit()
        name.sizeToFit()
        let tabHeight: CGFloat = 26
        tab.frame = NSRect(
            x: leftInset, y: (height - tabHeight) / 2,
            width: 10 + number.frame.width + 8 + name.frame.width + 10, height: tabHeight
        )
        number.setFrameOrigin(NSPoint(x: 10, y: (tabHeight - number.frame.height) / 2))
        name.setFrameOrigin(NSPoint(x: number.frame.maxX + 8, y: (tabHeight - name.frame.height) / 2))

        cwd.sizeToFit()
        let cwdWidth = max(0, min(cwd.frame.width, bounds.width - tab.frame.maxX - 28))
        cwd.frame = NSRect(
            x: bounds.width - 14 - cwdWidth, y: (height - cwd.frame.height) / 2,
            width: cwdWidth, height: cwd.frame.height
        )
        line.frame = NSRect(x: 0, y: height - 1, width: bounds.width, height: 1)
    }
}
