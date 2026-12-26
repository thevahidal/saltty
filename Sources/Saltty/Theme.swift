import AppKit

// Colors from the saltty design canvas.
enum Theme {
    static let look = Settings.load().look
    static let window = NSColor(hex: 0x0C0C0D)
    // Behind a pane; the terminal's own background.
    static let card = NSColor(hex: 0x0F0F11)
    static let cardRadius: CGFloat = look == .floating ? 10 : 0
    static let line = NSColor(hex: 0x1E1E21)
    static let raised = NSColor(hex: 0x1A1A1D)
    static let raisedBorder = NSColor(hex: 0x2A2A2F)
    static let panel = NSColor(hex: 0x151517)
    static let panelLine = NSColor(hex: 0x222226)
    static let text = NSColor(hex: 0xF4F4F5)
    static let muted = NSColor(hex: 0xA1A1AA)
    static let faint = NSColor(hex: 0x82828A)
    static let done = NSColor(hex: 0x7FB685)
    static let accent = NSColor(hex: 0xE5B567)
    static let underline = NSColor(hex: 0x4A4A50)
    // The tool in use and the element under the pointer.
    static let selected = NSColor(hex: 0x5B9CF2)
    // Keys that open more keys.
    static let prefix = NSColor(hex: 0xC9B6E4)
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension CALayer {
    // A status dot breathes while an agent works.
    func pulse(_ on: Bool) {
        guard on, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return removeAnimation(forKey: "pulse") }
        guard animation(forKey: "pulse") == nil else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue) = (1, 0.35)
        fade.duration = 0.9
        fade.autoreverses = true
        fade.repeatCount = .infinity
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        add(fade, forKey: "pulse")
    }
}

extension NSTextField {
    static func mono(_ text: String, size: CGFloat = 11, color: NSColor = Theme.muted, weight: NSFont.Weight = .regular) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .monospacedSystemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.sizeToFit()
        return label
    }
}

// A key drawn as a small key cap, like `⌘t`.
final class KeyCap: NSView {
    init(_ text: String, color: NSColor = Theme.text) {
        let label = NSTextField.mono(text, size: 10.5, color: color)
        super.init(frame: NSRect(x: 0, y: 0, width: label.frame.width + 10, height: 16))
        wantsLayer = true
        layer?.backgroundColor = Theme.raised.cgColor
        layer?.borderColor = Theme.raisedBorder.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 4
        label.setFrameOrigin(NSPoint(x: 5, y: (16 - label.frame.height) / 2))
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }
}
