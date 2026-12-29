import CoreGraphics

enum Axis: String, Codable {
    case horizontal // side by side
    case vertical // stacked

    func length(of size: CGSize) -> CGFloat { self == .horizontal ? size.width : size.height }
    func length(of rect: CGRect) -> CGFloat { length(of: rect.size) }
}

enum Direction: String, Codable {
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

enum PaneLayout {
    case even, grid, columns, rows, main
}

// What dropping a pane on another does: trade places, or go to one of its sides.
enum DropZone: Equatable {
    case swap
    case side(Direction)

    // The middle half swaps; elsewhere the nearest edge wins. Top-left origin.
    init(at point: CGPoint, in frame: CGRect, canSwap: Bool = true) {
        let x = (point.x - frame.minX) / max(frame.width, 1), y = (point.y - frame.minY) / max(frame.height, 1)
        if canSwap, abs(x - 0.5) < 0.25, abs(y - 0.5) < 0.25 {
            self = .swap
            return
        }
        let edges: [(Direction, CGFloat)] = [(.left, x), (.right, 1 - x), (.up, y), (.down, 1 - y)]
        self = .side(edges.min { $0.1 < $1.1 }!.0)
    }

    // The side of `frame` whose band of `width` holds the point, nearest first.
    static func edge(at point: CGPoint, in frame: CGRect, width: CGFloat) -> Direction? {
        let edges: [(Direction, CGFloat)] = [
            (.left, point.x - frame.minX), (.right, frame.maxX - point.x),
            (.up, point.y - frame.minY), (.down, frame.maxY - point.y),
        ]
        return edges.filter { (0..<width).contains($0.1) }.min { $0.1 < $1.1 }?.0
    }

    // The part of the target the dropped pane would take.
    func area(of frame: CGRect) -> CGRect {
        guard case .side(let direction) = self else { return frame }
        var area = frame
        if direction.axis == .horizontal { area.size.width /= 2 } else { area.size.height /= 2 }
        if direction == .right { area.origin.x += area.width }
        if direction == .down { area.origin.y += area.height }
        return area
    }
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
        splitting(target, direction, with: .leaf(new))
    }

    func splitting(_ target: Pane, _ direction: Direction, with new: SplitTree) -> SplitTree {
        switch self {
        case .leaf(let pane):
            return pane === target ? adding(new, direction) : self
        case .split(let axis, let ratio, let a, let b):
            return .split(axis, ratio, a.splitting(target, direction, with: new), b.splitting(target, direction, with: new))
        }
    }

    // The new pane takes the `direction` half of the whole layout.
    func adding(_ new: Pane, _ direction: Direction) -> SplitTree { adding(.leaf(new), direction) }

    func adding(_ new: SplitTree, _ direction: Direction) -> SplitTree {
        direction.isForward
            ? .split(direction.axis, 0.5, self, new)
            : .split(direction.axis, 0.5, new, self)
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

    func moving(_ pane: Pane, toEdge direction: Direction) -> SplitTree {
        removing(pane)?.adding(pane, direction) ?? self
    }

    func swapping(_ a: Pane, _ b: Pane) -> SplitTree {
        switch self {
        case .leaf(let pane): .leaf(pane === a ? b : pane === b ? a : pane)
        case .split(let axis, let ratio, let first, let second): .split(axis, ratio, first.swapping(a, b), second.swapping(a, b))
        }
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

    // The same panes in a preset layout. `main` is the large one in `.main`, by default the first.
    func arranged(_ layout: PaneLayout, main: Pane?, in rect: CGRect, gap: CGFloat) -> SplitTree {
        let panes = panes
        let leaves = panes.map { SplitTree.leaf($0) }
        let tree: SplitTree
        switch layout {
        case .even: tree = self
        case .columns: tree = Self.chain(.horizontal, leaves)
        case .rows: tree = Self.chain(.vertical, leaves)
        case .grid:
            tree = Self.grid(leaves, columns: Int(Double(panes.count).squareRoot().rounded(.up)))
        case .main:
            let big = panes.first { $0 === main } ?? panes[0]
            let others = panes.filter { $0 !== big }.map { SplitTree.leaf($0) }
            guard !others.isEmpty else { return self }
            let (_, side) = Self.slots(.horizontal, 0.6, rect, gap)
            return .split(.horizontal, 0.6, .leaf(big), Self.grid(others, columns: others.count <= 4 ? 1 : Int(Double(others.count).squareRoot().rounded(.up))).evened(in: side, gap: gap))
        }
        return tree.evened(in: rect, gap: gap)
    }

    // `leaves` in rows of up to `columns`, the upper rows taking any extra.
    private static func grid(_ leaves: [SplitTree], columns: Int) -> SplitTree {
        let count = (leaves.count + columns - 1) / columns
        var rest = leaves[...]
        return chain(.vertical, (0..<count).map { row in
            let size = (rest.count + count - row - 1) / (count - row)
            defer { rest = rest.dropFirst(size) }
            return chain(.horizontal, Array(rest.prefix(size)))
        })
    }

    // One row or column of `parts`; `evened` gives them their sizes.
    private static func chain(_ axis: Axis, _ parts: [SplitTree]) -> SplitTree {
        parts.dropFirst().isEmpty ? parts[0] : .split(axis, 0.5, parts[0], chain(axis, Array(parts.dropFirst())))
    }

    // Gives `target` the width or height `size`. Growing takes from every pane beside it, in proportion to
    // what each side can spare above `minSize`; shrinking gives to its own row or column.
    // Nil when `target` spans the axis.
    func sizing(
        _ target: Pane, _ axis: Axis, to size: CGFloat, in rect: CGRect, gap: CGFloat, minSize: CGFloat
    ) -> SplitTree? {
        // The other side of each split along `axis` above `target`, and which row or column it is in.
        var others: [(row: Int, tree: SplitTree, rect: CGRect)] = []
        var (node, area, row, inRow) = (self, rect, 0, false)
        // What `target`'s innermost row or column holds it in.
        var part = (tree: self, rect: rect)
        while case .split(let own, let ratio, let a, let b) = node {
            let (ra, rb) = Self.slots(own, ratio, area, gap)
            let inFirst = a.panes.contains { $0 === target }
            let near = inFirst ? (tree: a, rect: ra) : (tree: b, rect: rb)
            if own == axis {
                if !inRow { row += 1 }
                others.append((row, inFirst ? b : a, inFirst ? rb : ra))
                part = near
            }
            (node, area, inRow) = (near.tree, near.rect, own == axis)
        }
        guard !others.isEmpty else { return nil }
        let current = axis.length(of: area)
        let grows = size > current
        let weights = others.map { other -> CGFloat in
            let length = axis.length(of: other.rect)
            if grows { return length - other.tree.minLength(axis, in: other.rect, gap: gap, minSize: minSize) }
            return other.row == row ? length : 0
        }
        let total = max(weights.reduce(0, +), 1)
        let delta = grows
            ? min(size - current, total)
            : max(size - current, part.tree.minLength(axis, in: part.rect, gap: gap, minSize: minSize) - current)
        var changes = weights.map { -delta * $0 / total }[...]
        return changing(&changes, beside: target, axis, to: axis.length(of: rect), in: rect, gap: gap, minSize: minSize)
    }

    // Rebuilds the splits above `target` at `length`, adding the next of `changes` to each other side along `axis`.
    private func changing(
        _ changes: inout ArraySlice<CGFloat>, beside target: Pane, _ axis: Axis, to length: CGFloat,
        in rect: CGRect, gap: CGFloat, minSize: CGFloat
    ) -> SplitTree {
        guard case .split(let own, let ratio, let a, let b) = self else { return self }
        let (ra, rb) = Self.slots(own, ratio, rect, gap)
        let inFirst = a.panes.contains { $0 === target }
        var (nearLength, farLength) = (length, length)
        if own == axis {
            farLength = axis.length(of: inFirst ? rb : ra) + changes.removeFirst()
            nearLength = length - gap - farLength
        }
        let near = (inFirst ? a : b).changing(
            &changes, beside: target, axis, to: nearLength, in: inFirst ? ra : rb, gap: gap, minSize: minSize)
        let far = (inFirst ? b : a).fitting(axis, to: farLength, in: inFirst ? rb : ra, gap: gap, minSize: minSize)
        let share = own == axis ? (inFirst ? nearLength : farLength) / max(1, length - gap) : ratio
        return .split(own, share, inFirst ? near : far, inFirst ? far : near)
    }

    // This subtree at `length`: shrinking takes what each side can spare, growing keeps proportions.
    private func fitting(_ axis: Axis, to length: CGFloat, in rect: CGRect, gap: CGFloat, minSize: CGFloat) -> SplitTree {
        guard case .split(let own, let ratio, let a, let b) = self else { return self }
        let (ra, rb) = Self.slots(own, ratio, rect, gap)
        guard own == axis else {
            return .split(
                own, ratio,
                a.fitting(axis, to: length, in: ra, gap: gap, minSize: minSize),
                b.fitting(axis, to: length, in: rb, gap: gap, minSize: minSize))
        }
        let delta = length - axis.length(of: rect)
        var (first, second) = (axis.length(of: ra), axis.length(of: rb))
        if delta < 0 {
            first -= a.minLength(axis, in: ra, gap: gap, minSize: minSize)
            second -= b.minLength(axis, in: rb, gap: gap, minSize: minSize)
        }
        let new = axis.length(of: ra) + delta * first / max(first + second, 1)
        return .split(
            axis, new / max(1, length - gap),
            a.fitting(axis, to: new, in: ra, gap: gap, minSize: minSize),
            b.fitting(axis, to: length - gap - new, in: rb, gap: gap, minSize: minSize))
    }

    // How short this subtree can get with no pane under `minSize`; panes already under it stay as they are.
    private func minLength(_ axis: Axis, in rect: CGRect, gap: CGFloat, minSize: CGFloat) -> CGFloat {
        guard case .split(let own, let ratio, let a, let b) = self else { return min(minSize, axis.length(of: rect)) }
        let (ra, rb) = Self.slots(own, ratio, rect, gap)
        let first = a.minLength(axis, in: ra, gap: gap, minSize: minSize)
        let second = b.minLength(axis, in: rb, gap: gap, minSize: minSize)
        return own == axis ? first + gap + second : max(first, second)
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
    // index of the one holding `target`, for the innermost such chain around `target`.
    private func arranging(
        _ axis: Axis, around target: Pane, in rect: CGRect, gap: CGFloat,
        sizes change: ([CGFloat], Int) -> [CGFloat]
    ) -> SplitTree {
        guard case .split(let own, let ratio, let a, let b) = self else { return self }
        guard own == axis else {
            let (ra, rb) = Self.slots(own, ratio, rect, gap)
            return .split(
                own, ratio,
                a.arranging(axis, around: target, in: ra, gap: gap, sizes: change),
                b.arranging(axis, around: target, in: rb, gap: gap, sizes: change)
            )
        }
        let parts = parts(axis, in: rect, gap: gap)
        guard let index = parts.firstIndex(where: { $0.tree.panes.contains { $0 === target } }) else { return self }
        var trees = parts.map(\.tree)
        var sizes = parts.map { axis.length(of: $0.rect) }
        let sides: [Direction] = axis == .horizontal ? [.left, .right] : [.up, .down]
        if sides.contains(where: { trees[index].divider(of: target, $0) != nil }) {
            trees[index] = trees[index].arranging(axis, around: target, in: parts[index].rect, gap: gap, sizes: change)
        } else {
            sizes = change(sizes, index)
        }
        var rest = Array(zip(trees, sizes))[...]
        return rebuilt(axis, gap, &rest).tree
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

    // The next or previous pane by number, for when only one shows. nil past the ends, unless wrapping.
    func adjacent(to pane: Pane, _ direction: Direction, wrap: Bool = false) -> Pane? {
        let panes = self.panes
        guard let from = panes.firstIndex(where: { $0 === pane }) else { return nil }
        let to = from + (direction.isForward ? 1 : -1)
        if panes.indices.contains(to) { return panes[to] }
        return wrap && panes.count > 1 ? panes[(to + panes.count) % panes.count] : nil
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
