enum LeaderAction {
    case splitRight, splitDown, close
    case focus(Direction)
}

struct LeaderController {
    private(set) var isPending = false

    private let keys: [String: LeaderAction] = [
        "v": .splitRight,
        "s": .splitDown,
        "x": .close,
        "h": .focus(.left),
        "j": .focus(.down),
        "k": .focus(.up),
        "l": .focus(.right),
    ]

    mutating func start() { isPending = true }

    // Any key ends pending mode, so unknown keys cancel.
    mutating func handle(_ key: String) -> LeaderAction? {
        isPending = false
        return keys[key]
    }
}
