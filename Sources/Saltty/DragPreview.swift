import AppKit
import WebKit

// What follows the pointer while something is dragged out of its place: a card that springs after it.
final class DragPreview: NSView {
    // `tab`: over a gap in the tab bar. `into`: over a tab that would take it.
    enum Mode { case card, tab, into }

    // A pane's picture, at its place as fractions of the card.
    struct Tile {
        let rect: CGRect
        let contents: Any?
        let web: WKWebView?

        @MainActor init(_ view: NSView, at rect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) {
            self.rect = rect
            web = (view as? BrowserPane)?.page.webView ?? (view as? BrowserView)?.webView
            contents = web == nil ? view.layer?.contents : nil
        }
    }

    private static var panel: NSPanel?
    private static var view: DragPreview? { panel?.contentView as? DragPreview }
    // So a search for the window under the pointer can skip this one.
    static var windowNumber: Int { panel?.windowNumber ?? 0 }

    // What is dragged; its title can change on the way.
    private let source: ObjectIdentifier
    private let full: NSSize
    private let card = CALayer(), clip = CALayer(), picture = CALayer()
    private let name = CATextLayer(), caption = CATextLayer()
    private var tiles: [(rect: CGRect, layer: CALayer)] = []
    private var x: Spring, y: Spring, w: Spring, h: Spring
    private var tilt = Spring(0, k: 260, c: 22), zoom = Spring(1), opacity = Spring(1), body = Spring(1)
    private var mode = Mode.card
    private var pointer = NSPoint.zero
    private var target: CGRect?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0

    // `from` is where it is lifted from, on screen.
    private init(_ source: ObjectIdentifier, title: String, from: CGRect, size: NSSize, tiles: [Tile]) {
        self.source = source
        let scale = min(0.5, 260 / max(size.width, 1), 220 / max(size.height, 1))
        full = NSSize(width: max(140, size.width * scale), height: max(84, size.height * scale))
        (x, y) = (Spring(from.midX, k: 1100, c: 62), Spring(from.midY, k: 1100, c: 62))
        (w, h) = (Spring(from.width), Spring(from.height))
        super.init(frame: .zero)
        wantsLayer = true
        card.backgroundColor = Theme.raised.cgColor
        card.borderColor = Theme.accent.cgColor
        card.borderWidth = 1.5
        card.shadowColor = NSColor.black.cgColor
        (card.shadowOpacity, card.shadowRadius, card.shadowOffset) = (0.7, 26, CGSize(width: 0, height: -16))
        clip.masksToBounds = true
        for text in [name, caption] {
            text.contentsScale = 2
            text.truncationMode = .end
            text.fontSize = 12
            text.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            text.foregroundColor = Theme.text.cgColor
        }
        name.string = title
        caption.foregroundColor = Theme.accent.cgColor
        caption.alignmentMode = .center
        card.addSublayer(clip)
        clip.addSublayer(picture)
        clip.addSublayer(name)
        for tile in tiles {
            let layer = CALayer()
            layer.backgroundColor = Theme.card.cgColor
            layer.contents = tile.contents
            layer.masksToBounds = true
            picture.addSublayer(layer)
            self.tiles.append((tile.rect, layer))
            tile.web?.takeSnapshot(with: nil) { image, _ in MainActor.assumeIsolated { layer.contents = image } }
        }
        layer?.addSublayer(card)
        layer?.addSublayer(caption)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    // `lifted` is asked once, as the drag starts: where from, how big, and pictures of what's in it.
    static func show(
        _ title: String, of source: NSView, action: String, mode: Mode = .card, at point: NSPoint,
        lifted: () -> (from: CGRect, size: NSSize, tiles: [Tile])
    ) {
        if view?.source != ObjectIdentifier(source) || view?.target != nil {
            hide()
            let (from, size, tiles) = lifted()
            let view = DragPreview(ObjectIdentifier(source), title: title, from: from, size: size, tiles: tiles)
            let panel = makePanel()
            panel.contentView = view
            self.panel = panel
        }
        guard let panel, let view else { return }
        // Covers the pointer's screen, so the card can lag behind or fly off.
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }), panel.frame != screen.frame {
            panel.setFrame(screen.frame, display: false)
        }
        (view.pointer, view.mode) = (point, mode)
        view.name.string = title
        view.caption.string = mode == .card && action != "No change" ? action : ""
        if !panel.isVisible { panel.orderFront(nil) }
        view.run()
    }

    // Where the card is on screen, for what was dropped to take over from.
    static var cardFrame: CGRect? {
        guard let view, view.target == nil else { return nil }
        let size = NSSize(width: view.w.x * view.zoom.x, height: view.h.x * view.zoom.x)
        return CGRect(x: view.x.x - size.width / 2, y: view.y.x - size.height / 2, width: size.width, height: size.height)
    }

    // Shrinks into a tab, at this place on screen, and is gone.
    static func fly(into frame: CGRect) {
        guard let view, !reducesMotion else { return hide() }
        view.target = frame
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak view] in
            MainActor.assumeIsolated { if let view, view === Self.view { hide() } }
        }
    }

    static func hide() {
        view?.link?.invalidate()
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
        panel.hasShadow = false
        panel.backgroundColor = .clear
        return panel
    }

    private func run() {
        guard link == nil else { return }
        last = CACurrentMediaTime()
        link = displayLink(target: self, selector: #selector(frame(_:)))
        link?.add(to: .main, forMode: .common)
        step(0)
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        step(min(0.032, now - last))
        last = now
    }

    func step(_ dt: CGFloat) {
        let tab = NSSize(width: Self.tabWidth(name.string as? String ?? ""), height: 28)
        if let target {
            (x.to, y.to, zoom.to, opacity.to, tilt.to) = (target.midX, target.midY, 0.3, 0, 0)
        } else {
            let size = mode == .card ? full : tab
            (w.to, h.to, body.to, zoom.to) = (size.width, size.height, mode == .card ? 1 : 0, mode == .into ? 0.86 : 1)
            switch mode {
            case .card: (x.to, y.to) = (pointer.x + w.x * 0.2, pointer.y - h.x / 2 + 14)
            case .tab: (x.to, y.to) = (pointer.x, pointer.y)
            case .into: (x.to, y.to) = (pointer.x, pointer.y - 28)
            }
            tilt.to = max(-0.11, min(0.11, -x.v * 0.0001))
        }
        for spring in [\DragPreview.x, \.y, \.w, \.h, \.tilt, \.zoom, \.opacity, \.body] {
            if reducesMotion { self[keyPath: spring].x = self[keyPath: spring].to } else { self[keyPath: spring].step(dt) }
        }
        draw()
    }

    private func draw() {
        guard let origin = window?.frame.origin else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let bounds = CGRect(x: 0, y: 0, width: max(20, w.x), height: max(20, h.x))
        card.bounds = bounds
        card.position = CGPoint(x: x.x - origin.x, y: y.x - origin.y)
        card.transform = CATransform3DScale(CATransform3DMakeRotation(tilt.x, 0, 0, 1), zoom.x, zoom.x, 1)
        card.opacity = Float(max(0, min(1, opacity.x)))
        card.cornerRadius = mode == .card ? 10 : 8
        card.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
        clip.frame = bounds
        clip.cornerRadius = card.cornerRadius
        name.frame = CGRect(x: 12, y: bounds.height - 22, width: max(0, bounds.width - 24), height: 16)
        picture.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - 28))
        picture.opacity = Float(max(0, min(1, body.x)))
        for (rect, layer) in tiles {
            layer.frame = CGRect(
                x: rect.minX * bounds.width, y: (1 - rect.maxY) * picture.bounds.height,
                width: rect.width * bounds.width, height: rect.height * picture.bounds.height).insetBy(dx: 1, dy: 1)
        }
        caption.frame = CGRect(x: card.position.x - 120, y: card.position.y - bounds.height / 2 - 26, width: 240, height: 16)
        caption.opacity = card.opacity
        CATransaction.commit()
    }

    // About as wide as the tab it would become.
    static func tabWidth(_ title: String) -> CGFloat {
        min(220, 56 + (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width)
    }
}

// Drags are polled: macOS drops their mouse events, as when the pressed view is hidden.
@MainActor func pollPointer(_ track: @escaping @MainActor (NSPoint, Bool) -> Void) -> Timer {
    let timer = Timer(timeInterval: 1 / 60, repeats: true) { _ in
        MainActor.assumeIsolated {
            if let guest = MirrorGuest.shared { return track(guest.pointer, guest.isPressed) }
            track(NSEvent.mouseLocation, NSEvent.pressedMouseButtons & 1 != 0)
        }
    }
    RunLoop.main.add(timer, forMode: .common)
    return timer
}
