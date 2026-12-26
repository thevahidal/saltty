import AppKit

// Find in page, floating over its top right corner.
final class FindBar: NSView, NSTextFieldDelegate {
    var onFind: (_ text: String, _ backwards: Bool, _ typing: Bool) -> Void = { _, _, _ in }
    var onClose: () -> Void = {}
    private let field = NSTextField()
    var text: String { field.stringValue }
    var found = true { didSet { field.textColor = found ? Theme.text : MarkupView.colors[0] } }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 240, height: 30))
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        layer?.borderColor = Theme.raisedBorder.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 6
        isHidden = true
        field.frame = bounds.insetBy(dx: 10, dy: 7)
        field.autoresizingMask = .width
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.textColor = Theme.text
        field.drawsBackground = false
        field.isBordered = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.placeholderString = "find"
        field.delegate = self
        addSubview(field)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    func edit() {
        isHidden = false
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    func controlTextDidChange(_ notification: Notification) { onFind(text, false, true) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(insertNewline(_:)) {
            onFind(text, NSApp.currentEvent?.modifierFlags.contains(.shift) == true, false)
        } else if selector == #selector(cancelOperation(_:)) {
            onClose()
        } else {
            return false
        }
        return true
    }
}
