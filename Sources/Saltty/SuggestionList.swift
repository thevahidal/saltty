import AppKit

// Visited pages that match the address being typed, below the address bar.
final class SuggestionList: NSView {
    static let rowHeight: CGFloat = 24
    var onPick: (Visit) -> Void = { _ in }
    var visits: [Visit] = [] {
        didSet {
            selected = nil
            isHidden = visits.isEmpty
        }
    }
    private var selected: Int? { didSet { needsDisplay = true } }
    var picked: Visit? { selected.map { visits[$0] } }
    var height: CGFloat { CGFloat(visits.count) * Self.rowHeight + 8 }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.borderColor = Theme.raisedBorder.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 6
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    // Past either end is the typed text again.
    func step(_ offset: Int) {
        let next = (selected ?? (offset > 0 ? -1 : visits.count)) + offset
        selected = visits.indices.contains(next) ? next : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        for (i, visit) in visits.enumerated() {
            let row = NSRect(x: 4, y: 4 + CGFloat(i) * Self.rowHeight, width: bounds.width - 8, height: Self.rowHeight)
            if i == selected {
                Theme.raisedBorder.setFill()
                NSBezierPath(roundedRect: row, xRadius: 4, yRadius: 4).fill()
            }
            let text = NSMutableAttributedString(string: shortAddress(visit.url), attributes: [.foregroundColor: Theme.text])
            text.append(NSAttributedString(string: "  " + visit.title, attributes: [.foregroundColor: Theme.faint]))
            text.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .paragraphStyle: style],
                               range: NSRange(location: 0, length: text.length))
            text.draw(in: row.insetBy(dx: 6, dy: (Self.rowHeight - text.size().height) / 2))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let index = Int((convert(event.locationInWindow, from: nil).y - 4) / Self.rowHeight)
        if visits.indices.contains(index) { onPick(visits[index]) }
    }
}
