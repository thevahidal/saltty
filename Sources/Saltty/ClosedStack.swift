import Foundation

enum Closed: Equatable {
    case tab(TabSpec, pinnedFile: String?)
    case pane(LayoutSpec)
    case browserTab(URL, pane: Int, profile: String?)
}

struct ClosedStack {
    static let limit = 10
    private(set) var items: [Closed] = []

    mutating func push(_ item: Closed) {
        items.append(item)
        if items.count > Self.limit { items.removeFirst() }
    }

    mutating func pop() -> Closed? { items.popLast() }
}
