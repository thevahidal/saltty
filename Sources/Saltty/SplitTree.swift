import CoreGraphics

enum Axis {
    case horizontal // side by side
    case vertical // stacked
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
}
