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
