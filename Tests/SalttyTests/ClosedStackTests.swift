import Testing
@testable import Saltty

@Test func reopensMostRecentFirst() {
    var stack = ClosedStack()
    let a = Closed.pane(.pane(cwd: "/a", command: nil))
    let b = Closed.tab(TabSpec(name: "b", layout: .pane(cwd: "/b", command: nil)), pinnedFile: nil)
    stack.push(a)
    stack.push(b)
    #expect(stack.pop() == b)
    #expect(stack.pop() == a)
    #expect(stack.pop() == nil)
}

@Test func keepsOnlyTheLastFew() {
    var stack = ClosedStack()
    for i in 0..<(ClosedStack.limit + 3) { stack.push(.pane(.pane(cwd: "/\(i)", command: nil))) }
    #expect(stack.items.count == ClosedStack.limit)
    #expect(stack.items.first == .pane(.pane(cwd: "/3", command: nil)))
}
