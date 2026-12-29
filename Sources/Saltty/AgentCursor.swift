import AppKit

// Shows where an agent acts on a page. saltty draws it, so the page can't see it and screenshots don't have it.
final class AgentCursor: PassThroughView {
    static let glideTime = 0.2
    // Its corner is the arrow's tip.
    private let mark = CALayer()
    private var fade: DispatchWorkItem?
    private var keys: NSView?
    private var isShown: Bool { mark.opacity > 0 }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 17), CGPoint(x: 4.5, y: 13), CGPoint(x: 11.5, y: 12.5)])
        path.closeSubpath()
        let arrow = CAShapeLayer()
        arrow.path = path
        arrow.fillColor = Theme.accent.cgColor
        arrow.strokeColor = Theme.window.cgColor
        arrow.lineWidth = 1.5
        arrow.lineJoin = .round
        let label = CATextLayer()
        label.string = NSAttributedString(string: "agent", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .bold), .foregroundColor: Theme.window])
        label.contentsScale = 2
        label.alignmentMode = .center
        label.frame = CGRect(x: 0, y: 2, width: 42, height: 14)
        let chip = CALayer()
        chip.backgroundColor = Theme.accent.cgColor
        chip.cornerRadius = 8
        chip.frame = CGRect(x: 12, y: 15, width: 42, height: 17)
        chip.addSublayer(label)
        mark.addSublayer(chip)
        mark.addSublayer(arrow)
        mark.anchorPoint = .zero
        mark.opacity = 0
        mark.shadowOpacity = 0.4
        mark.shadowRadius = 4
        mark.shadowOffset = CGSize(width: 0, height: 2)
        layer?.addSublayer(mark)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    func glide(to point: CGPoint) {
        let from = isShown ? mark.presentation()?.position ?? mark.position : CGPoint(x: point.x + 50, y: point.y + 40)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mark.position = point
        mark.opacity = 1
        CATransaction.commit()
        if !reducesMotion {
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = NSValue(point: from)
            move.duration = Self.glideTime
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            mark.add(move, forKey: "glide")
        }
        fade?.cancel()
        let fade = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.mark.opacity = 0 } }
        self.fade = fade
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: fade)
    }

    // Shows the shortcut the agent has just pressed, in the bottom right corner.
    func press(_ names: [String]) {
        keys?.removeFromSuperview()
        let label = NSTextField.mono("agent pressed", color: Theme.window, weight: .bold)
        let row = NSStackView(views: [label] + names.map { name in
            let cap = KeyCap(name)
            cap.widthAnchor.constraint(equalToConstant: cap.frame.width).isActive = true
            cap.heightAnchor.constraint(equalToConstant: cap.frame.height).isActive = true
            return cap
        })
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        row.wantsLayer = true
        row.layer?.backgroundColor = Theme.accent.cgColor
        row.layer?.cornerRadius = 10
        row.setFrameSize(row.fittingSize)
        row.setFrameOrigin(NSPoint(x: bounds.width - row.frame.width - 16, y: bounds.height - row.frame.height - 44))
        addSubview(row)
        keys = row
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak row] in MainActor.assumeIsolated { row?.removeFromSuperview() } }
    }

    func ripple() {
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -20, y: -20, width: 40, height: 40), transform: nil)
        ring.position = mark.position
        ring.fillColor = Theme.accent.withAlphaComponent(0.25).cgColor
        ring.strokeColor = Theme.accent.cgColor
        ring.lineWidth = 2
        ring.opacity = 0
        layer?.insertSublayer(ring, below: mark)
        let grow = CABasicAnimation(keyPath: "transform.scale"), vanish = CABasicAnimation(keyPath: "opacity")
        (grow.fromValue, grow.toValue) = (0.2, 1)
        (vanish.fromValue, vanish.toValue) = (1, 0)
        let both = CAAnimationGroup()
        both.animations = [grow, vanish]
        both.duration = 0.45
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(both, forKey: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { ring.removeFromSuperlayer() } }
    }
}
