import AppKit

// A damped spring stepped by hand, for what follows the pointer.
struct Spring {
    var x: CGFloat
    var to: CGFloat
    var v: CGFloat = 0
    let k: CGFloat
    let c: CGFloat

    init(_ x: CGFloat, k: CGFloat = 420, c: CGFloat = 34) { (self.x, self.to, self.k, self.c) = (x, x, k, c) }

    mutating func step(_ dt: CGFloat) {
        for _ in 0..<4 {
            v += ((to - x) * k - v * c) * dt / 4
            x += v * dt / 4
        }
    }
}

@MainActor var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

extension NSView {
    // Where it is on screen right now, mid-flight or not, in its superview.
    var shownFrame: CGRect { layer?.presentation()?.frame ?? layer?.frame ?? frame }

    // Springs from an old place to its own. Only the layer moves: animating the frame would resize a terminal every step.
    func spring(from old: CGRect, scaling: Bool = true) {
        guard !reducesMotion, let layer, !layer.frame.isEmpty, !old.isEmpty else { return }
        let to = layer.frame, anchor = layer.position
        let x = scaling ? old.width / to.width : 1, y = scaling ? old.height / to.height : 1
        let shift = CATransform3DMakeTranslation(
            old.minX - anchor.x - x * (to.minX - anchor.x), old.minY - anchor.y - y * (to.minY - anchor.y), 0)
        let start = CATransform3DScale(shift, x, y, 1)
        guard !CATransform3DIsIdentity(start) else { return }
        let animation = CASpringAnimation(keyPath: "transform")
        (animation.stiffness, animation.damping) = (420, 34)
        animation.fromValue = NSValue(caTransform3D: start)
        animation.duration = animation.settlingDuration
        layer.add(animation, forKey: "settle")
    }

    func roundCorners(_ radius: CGFloat, top: Bool = true, bottom: Bool = true) {
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.masksToBounds = radius > 0
        let low: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner], high: CACornerMask = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        layer?.maskedCorners = (top ? isFlipped ? low : high : []).union(bottom ? isFlipped ? high : low : [])
    }
}
