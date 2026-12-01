import AppKit

// Colors from the saltty design canvas.
enum Theme {
    static let window = NSColor(hex: 0x0C0C0D)
    static let line = NSColor(hex: 0x1E1E21)
    static let raised = NSColor(hex: 0x1A1A1D)
    static let raisedBorder = NSColor(hex: 0x2A2A2F)
    static let text = NSColor(hex: 0xF4F4F5)
    static let muted = NSColor(hex: 0xA1A1AA)
    static let faint = NSColor(hex: 0x82828A)
    static let accent = NSColor(hex: 0xE5B567)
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
