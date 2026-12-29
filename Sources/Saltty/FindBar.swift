import AppKit

// Find in page, floating over its top right corner.
final class FindBar: NSView, NSTextFieldDelegate {
    var onFind: (_ text: String) -> Void = { _ in }
    var onReturn: (_ backwards: Bool) -> Void = { _ in }
    var onClose: () -> Void = {}
    private let field = NSTextField()
    var text: String { field.stringValue }
    var isEditing: Bool { field.currentEditor() != nil }
    // "3 of 17"
    let place = NSTextField.mono("", color: Theme.muted)
    private let close = PaneHeaderView.button("xmark")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 30))
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.borderColor = Theme.raisedBorder.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 6
        isHidden = true
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.textColor = Theme.text
        field.drawsBackground = false
        field.isBordered = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.placeholderString = "find"
        field.delegate = self
        addSubview(field)
        addSubview(place)
        close.frame = NSRect(x: bounds.maxX - 28, y: 5, width: 20, height: 20)
        close.toolTip = "Close (esc)"
        close.target = self
        close.action = #selector(closed)
        addSubview(close)
        arrange()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    @objc private func closed() { onClose() }

    func show(index: Int, count: Int, more: Bool) {
        place.stringValue = text.isEmpty ? "" : count == 0 ? "no matches" : "\(index) of \(count)\(more ? "+" : "")"
        field.textColor = count == 0 && !text.isEmpty ? MarkupView.colors[0] : Theme.text
        arrange()
    }

    private func arrange() {
        place.sizeToFit()
        place.setFrameOrigin(NSPoint(x: close.frame.minX - 6 - place.frame.width, y: (bounds.height - place.frame.height) / 2))
        field.frame = NSRect(x: 10, y: 7, width: place.frame.minX - 16, height: bounds.height - 14)
    }

    func edit() {
        isHidden = false
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    func controlTextDidChange(_ notification: Notification) { onFind(text) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(insertNewline(_:)) {
            onReturn(NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
        } else if selector == #selector(cancelOperation(_:)) {
            onClose()
        } else {
            return false
        }
        return true
    }
}
