import CoreGraphics

enum Axis: String, Codable {
    case horizontal // side by side
    case vertical // stacked

    func length(of size: CGSize) -> CGFloat { self == .horizontal ? size.width : size.height }
    func length(of rect: CGRect) -> CGFloat { length(of: rect.size) }
}

enum Direction {
    case left, down, up, right

    var opposite: Direction {
        switch self {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
    }

    var axis: Axis {
        switch self {
        case .left, .right: .horizontal
        case .up, .down: .vertical
        }
    }

    // Toward the second child of a split.
    var isForward: Bool { self == .right || self == .down }
}

indirect enum SplitTree<Pane: AnyObject> {
    case leaf(Pane)
    // The ratio is the first child's share of the space.
    case split(Axis, CGFloat, SplitTree, SplitTree)

    // Which child to enter at each split: false is the first.
    typealias Path = [Bool]

    var panes: [Pane] {
        switch self {
        case .leaf(let pane): [pane]
        case .split(_, _, let a, let b): a.panes + b.panes
        }
    }

    // The new pane goes on the `direction` side of the target.
    func splitting(_ target: Pane, _ direction: Direction, with new: Pane) -> SplitTree {
        switch self {
        case .leaf(let pane):
            guard pane === target else { return self }
            switch direction {
            case .left: return .split(.horizontal, 0.5, .leaf(new), .leaf(pane))
            case .right: return .split(.horizontal, 0.5, .leaf(pane), .leaf(new))
            case .up: return .split(.vertical, 0.5, .leaf(new), .leaf(pane))
            case .down: return .split(.vertical, 0.5, .leaf(pane), .leaf(new))
            }
        case .split(let axis, let ratio, let a, let b):
            return .split(axis, ratio, a.splitting(target, direction, with: new), b.splitting(target, direction, with: new))
        }
    }

    func removing(_ target: Pane) -> SplitTree? {
        switch self {
        case .leaf(let pane):
            return pane === target ? nil : self
        case .split(let axis, let ratio, let a, let b):
            switch (a.removing(target), b.removing(target)) {
            case (nil, let rest), (let rest, nil): return rest
            case (let a?, let b?): return .split(axis, ratio, a, b)
            }
        }
    }

    // Top-left origin.
    func frames(in rect: CGRect, gap: CGFloat) -> [(Pane, CGRect)] {
        switch self {
        case .leaf(let pane):
            return [(pane, rect)]
        case .split(let axis, let ratio, let a, let b):
            let (ra, rb) = Self.slots(axis, ratio, rect, gap)
            return a.frames(in: ra, gap: gap) + b.frames(in: rb, gap: gap)
        }
    }

    private static func slots(_ axis: Axis, _ ratio: CGFloat, _ rect: CGRect, _ gap: CGFloat) -> (CGRect, CGRect) {
        switch axis {
        case .horizontal:
            let w = (rect.width - gap) * ratio
            return (
                CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height),
                CGRect(x: rect.minX + w + gap, y: rect.minY, width: rect.width - w - gap, height: rect.height)
            )
        case .vertical:
            let h = (rect.height - gap) * ratio
            return (
                CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h),
                CGRect(x: rect.minX, y: rect.minY + h + gap, width: rect.width, height: rect.height - h - gap)
            )
        }
    }

    // The line between the two children of each split, with the path to its split.
    func dividers(in rect: CGRect, gap: CGFloat) -> [(path: Path, axis: Axis, frame: CGRect)] {
        guard case .split(let axis, let ratio, let a, let b) = self else { return [] }
        let (ra, rb) = Self.slots(axis, ratio, rect, gap)
        let line = axis == .horizontal
            ? CGRect(x: ra.maxX, y: rect.minY, width: gap, height: rect.height)
            : CGRect(x: rect.minX, y: ra.maxY, width: rect.width, height: gap)
        let first = a.dividers(in: ra, gap: gap).map { ([false] + $0.path, $0.axis, $0.frame) }
        let second = b.dividers(in: rb, gap: gap).map { ([true] + $0.path, $0.axis, $0.frame) }
        return [([], axis, line)] + first + second
    }

    // The split whose divider is the nearest one on that side of the pane.
    func divider(of target: Pane, _ direction: Direction) -> Path? {
        guard case .split(let axis, _, let a, let b) = self else { return nil }
        let inFirst = a.panes.contains { $0 === target }
        guard inFirst || b.panes.contains(where: { $0 === target }) else { return nil }
        if let rest = (inFirst ? a : b).divider(of: target, direction) { return [!inFirst] + rest }
        return axis == direction.axis && inFirst == direction.isForward ? [] : nil
    }

    // `firstSize` gets the split's area, its axis and the first child's size, and returns the new size.
    // Both sides keep at least `minSize`.
    func resizing(
        _ path: Path, in rect: CGRect, gap: CGFloat, minSize: CGFloat,
        firstSize: (CGRect, Axis, CGFloat) -> CGFloat
    ) -> SplitTree {
        guard case .split(let axis, let ratio, let a, let b) = self else { return self }
        let (ra, rb) = Self.slots(axis, ratio, rect, gap)
        guard let second = path.first else {
            let space = max(1, axis.length(of: rect) - gap)
            let size = firstSize(rect, axis, axis.length(of: ra))
            let low = min(minSize / space, 0.5)
            return .split(axis, min(max(size / space, low), 1 - low), a, b)
        }
        let rest = Array(path.dropFirst())
        if second { return .split(axis, ratio, a, b.resizing(rest, in: rb, gap: gap, minSize: minSize, firstSize: firstSize)) }
        return .split(axis, ratio, a.resizing(rest, in: ra, gap: gap, minSize: minSize, firstSize: firstSize), b)
    }

    // Shares `target`'s row or column equally.
    func evening(_ axis: Axis, around target: Pane, in rect: CGRect, gap: CGFloat) -> SplitTree {
        arranging(axis, around: target, in: rect, gap: gap) { sizes, _ in
            sizes.map { _ in sizes.reduce(0, +) / CGFloat(sizes.count) }
        }
    }

    // Puts `pane` on the `direction` side of `target`, sharing that row or column equally.
    func moving(_ pane: Pane, _ direction: Direction, of target: Pane, in rect: CGRect, gap: CGFloat) -> SplitTree {
        guard pane !== target, let rest = removing(pane) else { return self }
        return rest.splitting(target, direction, with: pane).evening(direction.axis, around: pane, in: rect, gap: gap)
    }

    // Every row and column shared equally.
    func evened(in rect: CGRect, gap: CGFloat) -> SplitTree {
        guard case .split(let axis, _, _, _) = self else { return self }
        let parts = parts(axis, in: rect, gap: gap)
        let total = parts.map { axis.length(of: $0.rect) }.reduce(0, +)
        let size = total / CGFloat(parts.count)
        var rest = parts.map { ($0.tree.evened(in: $0.rect, gap: gap), size) }[...]
        return rebuilt(axis, gap, &rest).tree
    }

    // Gives `target` the width or height `size`. Growing takes from every row or column around it, in
    // proportion to what each part has above `minSize`; shrinking gives to its own neighbours.
    // Nil when `target` spans the axis.
    func sizing(
        _ target: Pane, _ axis: Axis, to size: CGFloat, in rect: CGRect, gap: CGFloat, minSize: CGFloat
    ) -> SplitTree? {
        let chains = chains(axis, around: target, in: rect, gap: gap)
        guard let inner = chains.last else { return nil }
        var sizes = chains.map { $0.parts.map { axis.length(of: $0.rect) } }
        let current = sizes[chains.count - 1][inner.index]
        if size > current {
            // What each other part can give before one of its panes is under `minSize`.
            let spare = chains.map { chain in
                chain.parts.enumerated().map { i, part -> CGFloat in
                    let smallest = part.tree.frames(in: part.rect, gap: gap).map { axis.length(of: $0.1) }.min() ?? 0
                    return i == chain.index ? 0 : axis.length(of: part.rect) * max(0, 1 - minSize / max(smallest, 1))
                }
            }
            let total = max(spare.joined().reduce(0, +), 1)
            let share = min(size - current, total) / total
            // Taken so far, from this row and the ones around it.
            var taken: CGFloat = 0
            for (level, chain) in chains.enumerated() {
                for i in sizes[level].indices { sizes[level][i] -= spare[level][i] * share }
                taken += spare[level].reduce(0, +) * share
                sizes[level][chain.index] += taken
            }
        } else {
            let new = max(size, min(minSize, current))
            let others = sizes[chains.count - 1].reduce(0, +) - current
            sizes[chains.count - 1] = sizes[chains.count - 1].enumerated().map { i, old in
                i == inner.index ? new : old + (current - new) * old / max(others, 1)
            }
        }
        return chains.indices.reduce(self) { tree, level in
            tree.arranging(axis, around: target, in: rect, gap: gap, level: chains.count - 1 - level) { _, _ in sizes[level] }
        }
    }

    // The split of one of `candidates` that leaves the resized panes roomiest, earlier candidates winning ties.
    // Nil when every split leaves one of them under `minimum`.
    func roomiestSplit(
        of candidates: [Pane], adding new: Pane, in rect: CGRect, gap: CGFloat, comfortable: CGSize, minimum: CGSize
    ) -> (pane: Pane, direction: Direction)? {
        let before = frames(in: rect, gap: gap)
        var best: (pane: Pane, direction: Direction)?
        var bestScore: CGFloat = 0
        for pane in candidates {
            for direction in [Direction.right, .down] {
                let after = splitting(pane, direction, with: new).evening(direction.axis, around: new, in: rect, gap: gap)
                let resized = after.frames(in: rect, gap: gap).filter { other, frame in
                    guard let old = before.first(where: { $0.0 === other })?.1 else { return true }
                    return abs(old.width - frame.width) > 0.5 || abs(old.height - frame.height) > 0.5
                }
                guard resized.allSatisfy({ $0.1.width >= minimum.width && $0.1.height >= minimum.height }) else { continue }
                let score = resized.map { min($0.1.width / comfortable.width, $0.1.height / comfortable.height) }.min() ?? 0
                if score > bestScore { (best, bestScore) = ((pane, direction), score) }
            }
        }
        return best
    }

    // A row or column is a chain of splits along one axis. `sizes` gets the sizes of its parts and the
    // index of the one holding `target`, for the chain `level` steps out from the innermost one.
    private func arranging(
        _ axis: Axis, around target: Pane, in rect: CGRect, gap: CGFloat, level: Int = 0,
        sizes change: ([CGFloat], Int) -> [CGFloat]
    ) -> SplitTree {
        guard case .split(let own, let ratio, let a, let b) = self else { return self }
        guard own == axis else {
            let (ra, rb) = Self.slots(own, ratio, rect, gap)
            return .split(
                own, ratio,
                a.arranging(axis, around: target, in: ra, gap: gap, level: level, sizes: change),
                b.arranging(axis, around: target, in: rb, gap: gap, level: level, sizes: change)
            )
        }
        let parts = parts(axis, in: rect, gap: gap)
        guard let index = parts.firstIndex(where: { $0.tree.panes.contains { $0 === target } }) else { return self }
        var trees = parts.map(\.tree)
        var sizes = parts.map { axis.length(of: $0.rect) }
        if trees[index].chains(axis, around: target, in: parts[index].rect, gap: gap).count > level {
            trees[index] = trees[index].arranging(axis, around: target, in: parts[index].rect, gap: gap, level: level, sizes: change)
        } else {
            sizes = change(sizes, index)
        }
        var rest = Array(zip(trees, sizes))[...]
        return rebuilt(axis, gap, &rest).tree
    }

    // Every row or column along `axis` around `target`, outermost first, with the index of the part holding it.
    private func chains(
        _ axis: Axis, around target: Pane, in rect: CGRect, gap: CGFloat
    ) -> [(parts: [(tree: SplitTree, rect: CGRect)], index: Int)] {
        guard case .split(let own, let ratio, let a, let b) = self else { return [] }
        guard own == axis else {
            let (ra, rb) = Self.slots(own, ratio, rect, gap)
            return a.chains(axis, around: target, in: ra, gap: gap) + b.chains(axis, around: target, in: rb, gap: gap)
        }
        let parts = parts(axis, in: rect, gap: gap)
        guard let index = parts.firstIndex(where: { $0.tree.panes.contains { $0 === target } }) else { return [] }
        return [(parts, index)] + parts[index].tree.chains(axis, around: target, in: parts[index].rect, gap: gap)
    }

    private func parts(_ axis: Axis, in rect: CGRect, gap: CGFloat) -> [(tree: SplitTree, rect: CGRect)] {
        guard case .split(let own, let ratio, let a, let b) = self, own == axis else { return [(self, rect)] }
        let (ra, rb) = Self.slots(axis, ratio, rect, gap)
        return a.parts(axis, in: ra, gap: gap) + b.parts(axis, in: rb, gap: gap)
    }

    // The same chain with new parts and sizes; returns its total size too.
    private func rebuilt(_ axis: Axis, _ gap: CGFloat, _ parts: inout ArraySlice<(SplitTree, CGFloat)>) -> (tree: SplitTree, size: CGFloat) {
        guard case .split(let own, _, let a, let b) = self, own == axis else {
            let (tree, size) = parts.removeFirst()
            return (tree, size)
        }
        let first = a.rebuilt(axis, gap, &parts)
        let second = b.rebuilt(axis, gap, &parts)
        let space = max(1, first.size + second.size)
        return (.split(axis, first.size / space, first.tree, second.tree), first.size + gap + second.size)
    }

    // The nearest pane on that side that overlaps on the other axis; ties go to the closest center.
    func neighbor(of pane: Pane, _ direction: Direction, in rect: CGRect, gap: CGFloat) -> Pane? {
        candidates(of: pane, direction, in: rect, gap: gap)
            .min { ($0.edge, $0.center) < ($1.edge, $1.center) }?.pane
    }

    // Wrapping around: the farthest pane on the opposite side.
    func wrapped(from pane: Pane, _ direction: Direction, in rect: CGRect, gap: CGFloat) -> Pane? {
        candidates(of: pane, direction.opposite, in: rect, gap: gap)
            .min { (-$0.edge, $0.center) < (-$1.edge, $1.center) }?.pane
    }

    // Panes fully on that side that overlap on the other axis, with their distance from `pane`.
    private func candidates(
        of pane: Pane, _ direction: Direction, in rect: CGRect, gap: CGFloat
    ) -> [(edge: CGFloat, center: CGFloat, pane: Pane)] {
        let all = frames(in: rect, gap: gap)
        guard let from = all.first(where: { $0.0 === pane })?.1 else { return [] }
        return all.compactMap { other, f -> (edge: CGFloat, center: CGFloat, pane: Pane)? in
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
    }
}
