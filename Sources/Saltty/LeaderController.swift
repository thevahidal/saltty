enum LeaderAction {
    case splitRight, splitDown, close
}

struct LeaderController {
    private(set) var isPending = false

    private let keys: [String: LeaderAction] = [
        "v": .splitRight,
        "s": .splitDown,
        "x": .close,
    ]

    mutating func start() { isPending = true }

    // Any key ends pending mode, so unknown keys cancel.
    mutating func handle(_ key: String) -> LeaderAction? {
        isPending = false
        return keys[key]
    }
}
