import CoreGraphics
import Testing
@testable import Saltty

private final class Pane {}

private let area = CGRect(x: 0, y: 0, width: 101, height: 100)

private func width(of pane: Pane, in tree: SplitTree<Pane>) -> CGFloat {
    tree.frames(in: area, gap: 1).first { $0.0 === pane }!.1.width
}

private func move(_ tree: SplitTree<Pane>, _ path: SplitTree<Pane>.Path, by delta: CGFloat) -> SplitTree<Pane> {
    tree.resizing(path, in: area, gap: 1, minSize: 20) { _, _, size in size + delta }
}

@Test func dividerOfPaneIsOnItsSide() {
    let a = Pane(), b = Pane(), c = Pane()
    let tree = SplitTree.leaf(a).splitting(a, .right, with: b).splitting(b, .down, with: c)
    #expect(tree.divider(of: a, .right) == [])
    #expect(tree.divider(of: b, .left) == [])
    #expect(tree.divider(of: b, .down) == [true])
    #expect(tree.divider(of: c, .up) == [true])
    #expect(tree.divider(of: a, .left) == nil)
    #expect(tree.divider(of: a, .down) == nil)
}

@Test func resizingMovesTheDivider() {
    let a = Pane(), b = Pane()
    let tree = move(.leaf(a).splitting(a, .right, with: b), [], by: 10)
    #expect(width(of: a, in: tree) == 60)
    #expect(width(of: b, in: tree) == 40)
}

@Test func resizingKeepsMinimumSize() {
    let a = Pane(), b = Pane()
    let base = SplitTree.leaf(a).splitting(a, .right, with: b)
    #expect(width(of: a, in: move(base, [], by: 1000)) == 80)
    #expect(width(of: a, in: move(base, [], by: -1000)) == 20)
}

@Test func resizingNestedSplitLeavesOthersAlone() {
    let a = Pane(), b = Pane(), c = Pane()
    let tree = move(.leaf(a).splitting(a, .right, with: b).splitting(b, .right, with: c), [true], by: 10)
    #expect(width(of: a, in: tree) == 50)
    #expect(width(of: b, in: tree) > width(of: c, in: tree))
}

@Test func dividersListEverySplit() {
    let a = Pane(), b = Pane(), c = Pane()
    let tree = SplitTree.leaf(a).splitting(a, .right, with: b).splitting(b, .down, with: c)
    let lines = tree.dividers(in: area, gap: 1)
    #expect(lines.map(\.path) == [[], [true]])
    #expect(lines.map(\.axis) == [.horizontal, .vertical])
}

@Test func eveningSharesTheRowEqually() {
    let a = Pane(), b = Pane(), c = Pane(), d = Pane()
    let wide = CGRect(x: 0, y: 0, width: 302, height: 100)
    let tree = SplitTree.leaf(a).splitting(a, .right, with: b).splitting(b, .right, with: c).splitting(c, .down, with: d)
        .evening(.horizontal, around: c, in: wide, gap: 1)
    let frames = tree.frames(in: wide, gap: 1)
    #expect(frames.map { $0.1.width.rounded() } == [100, 100, 100, 100])
    #expect(frames.last?.1.height != 100)
}

@Test func eveningLeavesOtherRowsAndColumnsAlone() {
    let a = Pane(), b = Pane(), c = Pane(), d = Pane()
    let base = move(.leaf(a).splitting(a, .right, with: b), [], by: 20)
    let tree = base.splitting(b, .down, with: c).splitting(c, .down, with: d).evening(.vertical, around: d, in: area, gap: 1)
    #expect(width(of: a, in: tree) == 70)
    let heights = tree.frames(in: area, gap: 1).dropFirst().map { $0.1.height.rounded() }
    #expect(heights == [33, 33, 33])
}

private let screen = CGRect(x: 0, y: 0, width: 1400, height: 900)
private let comfortable = CGSize(width: 480, height: 360)
private let minimum = CGSize(width: 400, height: 180)

private func spot(_ tree: SplitTree<Pane>, _ candidates: [Pane], in rect: CGRect = screen) -> (pane: Pane, direction: Direction)? {
    tree.roomiestSplit(of: candidates, adding: Pane(), in: rect, gap: 1, comfortable: comfortable, minimum: minimum)
}

@Test func roomiestSplitGoesRightThenStacks() {
    let a = Pane(), b = Pane()
    let first = spot(.leaf(a), [a])
    #expect(first?.pane === a && first?.direction == .right)
    let second = spot(.leaf(a).splitting(a, .right, with: b), [a, b])
    #expect(second?.pane === a && second?.direction == .down)
}

@Test func roomiestSplitOnlySplitsCandidates() {
    let a = Pane(), b = Pane()
    #expect(spot(.leaf(a).splitting(a, .right, with: b), [b])?.pane === b)
}

@Test func roomiestSplitRefusesWhenTooSmall() {
    let a = Pane()
    #expect(spot(.leaf(a), [a], in: CGRect(x: 0, y: 0, width: 400, height: 300)) == nil)
}

@Test func sizingSetsAPaneAndKeepsTheOthersProportional() {
    let a = Pane(), b = Pane(), c = Pane()
    let wide = CGRect(x: 0, y: 0, width: 302, height: 100)
    let base = SplitTree.leaf(a).splitting(a, .right, with: b).splitting(b, .right, with: c)
        .evening(.horizontal, around: c, in: wide, gap: 1)
    func widths(_ pane: Pane, _ size: CGFloat) -> [CGFloat]? {
        base.sizing(pane, .horizontal, to: size, in: wide, gap: 1, minSize: 20)?.frames(in: wide, gap: 1).map { $0.1.width.rounded() }
    }
    #expect(widths(b, 200) == [50, 200, 50])
    #expect(widths(a, 1000) == [260, 20, 20])
    #expect(widths(a, 1) == [20, 140, 140])
    #expect(base.sizing(a, .vertical, to: 50, in: wide, gap: 1, minSize: 20)?.panes == nil)
}

@Test func movingPutsAPaneBesideAnother() {
    let a = Pane(), b = Pane(), c = Pane()
    let tree = SplitTree.leaf(a).splitting(a, .right, with: b).splitting(b, .right, with: c)
        .moving(c, .down, of: a, in: area, gap: 1)
    #expect(tree.panes.map(ObjectIdentifier.init) == [a, c, b].map(ObjectIdentifier.init))
    #expect(tree.divider(of: a, .down) == [false])
    #expect(tree.moving(a, .down, of: a, in: area, gap: 1).panes.count == 3)
}

@Test func eveningEverythingResetsNestedSizes() {
    let a = Pane(), b = Pane(), c = Pane()
    let base = SplitTree.leaf(a).splitting(a, .right, with: b).splitting(b, .down, with: c)
    let tree = move(move(base, [], by: 30), [true], by: 30).evened(in: area, gap: 1)
    #expect(tree.frames(in: area, gap: 1).map { $0.1.width } == [50, 50, 50])
    #expect(tree.frames(in: area, gap: 1).dropFirst().map { $0.1.height } == [49.5, 49.5])
}

@Test func sizingWidensTheRowAroundWhenNeeded() {
    let a = Pane(), b = Pane(), d = Pane(), e = Pane()
    let wide = CGRect(x: 0, y: 0, width: 901, height: 100)
    let tree = SplitTree.leaf(a).splitting(a, .right, with: e).splitting(a, .down, with: d).splitting(a, .right, with: b)
    let sized = tree.sizing(a, .horizontal, to: 600, in: wide, gap: 1, minSize: 100)?.frames(in: wide, gap: 1)
    #expect(sized?.map { $0.1.width.rounded() } == [600, 126, 727, 173])
}

@Test func sizingTakesFromRoomyPanesWhenANeighbourIsSmall() {
    let a = Pane(), b = Pane(), c = Pane()
    let wide = CGRect(x: 0, y: 0, width: 1401, height: 100)
    let base = SplitTree.leaf(a).splitting(a, .right, with: b).splitting(b, .right, with: c)
        .resizing([], in: wide, gap: 1, minSize: 80) { _, _, _ in 700 }
        .resizing([true], in: wide, gap: 1, minSize: 80) { _, _, _ in 100 }
    let sized = base.sizing(a, .horizontal, to: 900, in: wide, gap: 1, minSize: 240)?.frames(in: wide, gap: 1)
    #expect(sized?.map { $0.1.width.rounded() } == [900, 100, 399])
}

@Test func sizingReachesThroughNestedRows() {
    let a = Pane(), b = Pane(), x = Pane(), y = Pane(), z = Pane(), w = Pane()
    let wide = CGRect(x: 0, y: 0, width: 2403, height: 100)
    let tree = SplitTree.leaf(a)
        .splitting(a, .right, with: w).splitting(a, .down, with: z)
        .splitting(a, .right, with: y).splitting(a, .down, with: x)
        .splitting(a, .right, with: b)
    let sized = tree.sizing(a, .horizontal, to: 900, in: wide, gap: 1, minSize: 100)?.frames(in: wide, gap: 1)
    #expect(sized?.first?.1.width.rounded() == 900)
}

@Test func shrinkingKeepsPanesAcrossAtTheMinimum() {
    let a = Pane(), b = Pane(), t = Pane(), c = Pane()
    let tall = CGRect(x: 0, y: 0, width: 1000, height: 901)
    let tree = SplitTree.leaf(a).splitting(a, .down, with: c).splitting(a, .right, with: t).splitting(a, .down, with: b)
    let heights = tree.sizing(t, .vertical, to: 135, in: tall, gap: 1, minSize: 120)?.frames(in: tall, gap: 1).map { $0.1.height.rounded() }
    #expect(heights == [120, 120, 241, 659])
}

@Test func growingTakesFromWidePanesInANestedNeighbour() {
    let t = Pane(), h1 = Pane(), h2 = Pane(), q = Pane()
    let wide = CGRect(x: 0, y: 0, width: 1401, height: 100)
    let tree = SplitTree.leaf(t).splitting(t, .right, with: h1).splitting(h1, .down, with: q).splitting(h1, .right, with: h2)
        .resizing([], in: wide, gap: 1, minSize: 20) { _, _, _ in 400 }
        .resizing([true, false], in: wide, gap: 1, minSize: 20) { _, _, _ in 250 }
    let widths = tree.sizing(t, .horizontal, to: 900, in: wide, gap: 1, minSize: 240)?.frames(in: wide, gap: 1).map { $0.1.width.rounded() }
    #expect(widths == [900, 240, 259, 500])
}

@Test func presetLayoutsShareTheSpace() {
    let panes = (0..<5).map { _ in Pane() }
    let tree = panes.dropFirst().reduce(SplitTree.leaf(panes[0])) { $0.splitting($0.panes.last!, .right, with: $1) }
    let rect = CGRect(x: 0, y: 0, width: 302, height: 201)
    let sizes = { (layout: PaneLayout) in
        tree.arranged(layout, main: panes[2], in: rect, gap: 1).frames(in: rect, gap: 1)
            .map { [Int($0.1.width.rounded()), Int($0.1.height.rounded())] }
    }
    #expect(sizes(.columns) == Array(repeating: [60, 201], count: 5))
    #expect(sizes(.rows) == Array(repeating: [302, 39], count: 5))
    #expect(sizes(.grid) == [[100, 100], [100, 100], [100, 100], [151, 100], [151, 100]])
    let main = tree.arranged(.main, main: panes[2], in: rect, gap: 1)
    #expect(main.panes.first === panes[2])
    #expect(sizes(.main) == [[181, 201], [120, 50], [120, 50], [120, 50], [120, 50]])
}

@Test func presetLayoutsLeaveALonePaneAlone() {
    let pane = Pane()
    for layout in [PaneLayout.even, .grid, .columns, .rows, .main] {
        #expect(SplitTree.leaf(pane).arranged(layout, main: pane, in: area, gap: 1).panes.count == 1)
    }
}

@Test func dropZonesAreTheMiddleOrTheNearestEdge() {
    let frame = CGRect(x: 100, y: 100, width: 200, height: 100)
    let zone = { (x: CGFloat, y: CGFloat) in DropZone(at: CGPoint(x: x, y: y), in: frame) }
    #expect(zone(200, 150) == .swap)
    #expect(zone(110, 150) == .side(.left))
    #expect(zone(290, 150) == .side(.right))
    #expect(zone(200, 105) == .side(.up))
    #expect(zone(200, 195) == .side(.down))
    #expect(DropZone.side(.down).area(of: frame) == CGRect(x: 100, y: 150, width: 200, height: 50))
}

@Test func swappingTradesPlaces() {
    let a = Pane(), b = Pane(), c = Pane()
    let tree = SplitTree.leaf(a).splitting(a, .right, with: b).splitting(b, .down, with: c).swapping(a, c)
    #expect(tree.panes.map(ObjectIdentifier.init) == [c, b, a].map(ObjectIdentifier.init))
}

@Test func aPaneFromAnotherTabOnlyGoesToASide() {
    let frame = CGRect(x: 0, y: 0, width: 200, height: 100)
    #expect(DropZone(at: CGPoint(x: 110, y: 50), in: frame, canSwap: false) == .side(.right))
}

@Test func gridOfSeventeenPanesIsNearSquare() {
    let panes = (0..<17).map { _ in Pane() }
    var tree = SplitTree.leaf(panes[0])
    for pane in panes.dropFirst() { tree = tree.splitting(panes[0], .down, with: pane) }
    let frames = tree.arranged(.grid, main: nil, in: area, gap: 1).frames(in: area, gap: 1)
    #expect(frames.count == 17)
    #expect(Set(frames.map(\.1.minY)).count == 4)
    #expect(Dictionary(grouping: frames, by: { $0.1.minY }).values.allSatisfy { (4...5).contains($0.count) })
    #expect(frames.allSatisfy { $0.1.width > 10 && $0.1.height > 10 })
}

@Test func mainLayoutGridsTheSidePanesWhenThereAreMany() {
    let panes = (0..<17).map { _ in Pane() }
    var tree = SplitTree.leaf(panes[0])
    for pane in panes.dropFirst() { tree = tree.splitting(panes[0], .down, with: pane) }
    let frames = tree.arranged(.main, main: nil, in: area, gap: 1).frames(in: area, gap: 1)
    let side = frames.dropFirst()
    #expect(side.count == 16)
    #expect(Set(side.map(\.1.minX)).count == 4)
    #expect(Set(side.map(\.1.minY)).count == 4)
}

@Test func movingToAnEdgeTakesThatHalfOfTheLayout() {
    let a = Pane(), b = Pane(), c = Pane()
    let tree = SplitTree.leaf(a).splitting(a, .right, with: b).splitting(b, .down, with: c).moving(c, toEdge: .left)
    let frames = tree.frames(in: area, gap: 1)
    let frame = { (pane: Pane) in frames.first { $0.0 === pane }!.1 }
    #expect(frame(c) == CGRect(x: 0, y: 0, width: 50, height: 100))
    #expect(frame(a).minX == 51 && frame(b).maxX == 101)
    #expect(frame(a).height == 100 && frame(b).height == 100)
}

@Test func addingAtAnEdgeWrapsTheWholeTree() {
    let a = Pane(), b = Pane(), new = Pane()
    let tree = SplitTree.leaf(a).splitting(a, .right, with: b).adding(new, .down)
    guard case .split(.vertical, 0.5, let first, .leaf(let last)) = tree else {
        Issue.record("not a root split")
        return
    }
    #expect(last === new)
    #expect(first.panes.map(ObjectIdentifier.init) == [a, b].map(ObjectIdentifier.init))
}

@Test func movingTheOnlyPaneToAnEdgeChangesNothing() {
    let a = Pane()
    guard case .leaf(let pane) = SplitTree.leaf(a).moving(a, toEdge: .up) else {
        Issue.record("split")
        return
    }
    #expect(pane === a)
}

@Test func edgeDropBandIsAlongTheTabsSides() {
    let frame = CGRect(x: 0, y: 0, width: 400, height: 200)
    let edge = { (x: CGFloat, y: CGFloat) in DropZone.edge(at: CGPoint(x: x, y: y), in: frame, width: 24) }
    #expect(edge(5, 100) == .left)
    #expect(edge(395, 100) == .right)
    #expect(edge(200, 10) == .up)
    #expect(edge(200, 190) == .down)
    #expect(edge(20, 5) == .up)
    #expect(edge(200, 100) == nil)
    #expect(edge(-5, 100) == nil)
}

@Test func adjacentFollowsPaneNumbers() {
    let (a, b, c) = (Pane(), Pane(), Pane())
    // a beside b over c.
    let tree = SplitTree.leaf(a).splitting(a, .right, with: b).splitting(b, .down, with: c)
    #expect(tree.adjacent(to: b, .right) === c)
    #expect(tree.adjacent(to: b, .down) === c)
    #expect(tree.adjacent(to: c, .left) === b)
    #expect(tree.adjacent(to: b, .up) === a)
    #expect(tree.adjacent(to: c, .right) == nil)
    #expect(tree.adjacent(to: c, .right, wrap: true) === a)
    #expect(tree.adjacent(to: a, .left, wrap: true) === c)
}
