import AppKit

// What follows the pointer while something is dragged out of its place.
final class DragPreview: NSView {
    private static var panel: NSPanel?
    // So a search for the window under the pointer can skip this one.
    static var windowNumber: Int { panel?.windowNumber ?? 0 }

    private let title: String
    // What letting go would do.
    private let action: String
    // Pane rectangles as fractions of the tab; empty draws just the title.
    private let panes: [CGRect]

    private init(title: String, action: String, panes: [CGRect]) {
        self.title = title
        self.action = action
        self.panes = panes
        super.init(frame: NSRect(origin: .zero, size: panes.isEmpty ? NSSize(width: 180, height: 44) : NSSize(width: 240, height: 184)))
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    static func show(_ title: String, action: String, panes: [CGRect] = [], at point: NSPoint) {
        let panel = panel ?? makePanel()
        self.panel = panel
        let old = panel.contentView as? DragPreview
        if old?.title != title || old?.action != action || old?.panes != panes {
            let view = DragPreview(title: title, action: action, panes: panes)
            panel.setContentSize(view.frame.size)
            panel.contentView = view
        }
        panel.setFrameTopLeftPoint(NSPoint(x: point.x - 40, y: point.y + 14))
        panel.orderFront(nil)
    }

    static func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        // Otherwise showing it over a full screen window switches Spaces, and the drag loses its mouse up.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.alphaValue = 0.92
        return panel
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        Theme.raised.setFill()
        card.fill()
        Theme.raisedBorder.setStroke()
        card.stroke()
        (title as NSString).draw(
            in: NSRect(x: 12, y: 6, width: bounds.width - 24, height: 17),
            withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: Theme.text])
        (action as NSString).draw(
            in: NSRect(x: 12, y: 23, width: bounds.width - 24, height: 15),
            withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Theme.accent])
        let area = NSRect(x: 6, y: 44, width: bounds.width - 12, height: bounds.height - 50)
        for pane in panes {
            let rect = NSRect(
                x: area.minX + pane.minX * area.width, y: area.minY + pane.minY * area.height,
                width: pane.width * area.width, height: pane.height * area.height)
            Theme.window.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill()
        }
    }
}

// Drags are polled: macOS drops their mouse events, as when the pressed view is hidden.
@MainActor func pollPointer(_ track: @escaping @MainActor (NSPoint, Bool) -> Void) -> Timer {
    let timer = Timer(timeInterval: 1 / 60, repeats: true) { _ in
        MainActor.assumeIsolated { track(NSEvent.mouseLocation, NSEvent.pressedMouseButtons & 1 != 0) }
    }
    RunLoop.main.add(timer, forMode: .common)
    return timer
}
