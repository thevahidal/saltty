import AppKit

// Says where a download went. A click shows it in Finder.
final class DownloadNotice: NSView {
    private let label = NSTextField.mono("", color: Theme.text)
    private var file: URL?
    private var hiding: Timer?
    var size: NSSize { NSSize(width: label.intrinsicContentSize.width + 20, height: 26) }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.borderColor = Theme.raisedBorder.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 6
        isHidden = true
        label.lineBreakMode = .byTruncatingMiddle
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    // `file` is nil until it's saved.
    func show(_ text: String, file: URL? = nil, done: Bool) {
        label.stringValue = text
        self.file = file
        isHidden = false
        superview?.needsLayout = true
        hiding?.invalidate()
        hiding = done ? .scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.isHidden = true }
        } : nil
    }

    override func layout() {
        super.layout()
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(x: 10, y: (bounds.height - height) / 2, width: max(0, bounds.width - 20), height: height)
    }

    // The label would otherwise take the click.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func mouseDown(with event: NSEvent) {
        if let file { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        isHidden = true
    }
}
