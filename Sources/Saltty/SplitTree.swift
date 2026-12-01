import CoreGraphics

enum Axis {
    case horizontal // side by side
    case vertical // stacked
}

enum Direction {
    case left, down, up, right
}

indirect enum SplitTree<Pane: AnyObject> {
    case leaf(Pane)
    case split(Axis, SplitTree, SplitTree)

    var panes: [Pane] {
        switch self {
        case .leaf(let pane): [pane]
        case .split(_, let a, let b): a.panes + b.panes
        }
    }

    func splitting(_ target: Pane, axis: Axis, with new: Pane) -> SplitTree {
        switch self {
        case .leaf(let pane):
            pane === target ? .split(axis, .leaf(pane), .leaf(new)) : self
        case .split(let ax, let a, let b):
            .split(ax, a.splitting(target, axis: axis, with: new), b.splitting(target, axis: axis, with: new))
        }
    }

    func removing(_ target: Pane) -> SplitTree? {
        switch self {
        case .leaf(let pane):
            return pane === target ? nil : self
        case .split(let axis, let a, let b):
            switch (a.removing(target), b.removing(target)) {
            case (nil, let rest), (let rest, nil): return rest
            case (let a?, let b?): return .split(axis, a, b)
            }
        }
    }

    // Top-left origin.
    func frames(in rect: CGRect, gap: CGFloat) -> [(Pane, CGRect)] {
        switch self {
        case .leaf(let pane):
            return [(pane, rect)]
        case .split(let axis, let a, let b):
            let (ra, rb): (CGRect, CGRect)
            switch axis {
            case .horizontal:
                let w = (rect.width - gap) / 2
                ra = CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height)
                rb = CGRect(x: rect.minX + w + gap, y: rect.minY, width: rect.width - w - gap, height: rect.height)
            case .vertical:
                let h = (rect.height - gap) / 2
                ra = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h)
                rb = CGRect(x: rect.minX, y: rect.minY + h + gap, width: rect.width, height: rect.height - h - gap)
            }
            return a.frames(in: ra, gap: gap) + b.frames(in: rb, gap: gap)
        }
    }

    // The nearest pane on that side that overlaps on the other axis; ties go to the closest center.
    func neighbor(of pane: Pane, _ direction: Direction, in rect: CGRect, gap: CGFloat) -> Pane? {
        let all = frames(in: rect, gap: gap)
        guard let from = all.first(where: { $0.0 === pane })?.1 else { return nil }
        let ranked = all.compactMap { other, f -> (CGFloat, CGFloat, Pane)? in
            let overlapsX = f.minX < from.maxX && f.maxX > from.minX
            let overlapsY = f.minY < from.maxY && f.maxY > from.minY
            let edge, center: CGFloat
            switch direction {
            case .left:
                guard overlapsY else { return nil }
                edge = from.minX - f.maxX
                center = abs(f.midY - from.midY)
            case .right:
                guard overlapsY else { return nil }
                edge = f.minX - from.maxX
                center = abs(f.midY - from.midY)
            case .up:
                guard overlapsX else { return nil }
                edge = from.minY - f.maxY
                center = abs(f.midX - from.midX)
            case .down:
                guard overlapsX else { return nil }
                edge = f.minY - from.maxY
                center = abs(f.midX - from.midX)
            }
            return edge >= 0 ? (edge, center, other) : nil
        }
        return ranked.min { ($0.0, $0.1) < ($1.0, $1.1) }?.2
    }
}
