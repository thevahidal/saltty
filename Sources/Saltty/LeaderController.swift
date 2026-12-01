import Foundation

enum LeaderAction {
    case focus(Direction)
    case split(Direction)
    case goToPane(Int)
    case close
    case newWorkspace
    case goToWorkspace(Int)
    case renameWorkspace
}

// saltty's keys: hold ⌘ and type, or tap ⌘ alone and then type. Same letters both ways.
struct LeaderController {
    enum Waiting { case none, leader, split, go }
    enum KeyResult { case pass, eat, perform(LeaderAction) }

    private(set) var waiting = Waiting.none
    private var cmdDownAt: TimeInterval?
    private var tapClean = false

    var isCmdHeld: Bool { cmdDownAt != nil }

    // `cmdOnly`: ⌘ is the only modifier down. `cmd`: ⌘ is down at all.
    mutating func modifiersChanged(cmdOnly: Bool, cmd: Bool, at time: TimeInterval) {
        if cmdOnly, cmdDownAt == nil {
            cmdDownAt = time
            tapClean = true
        } else if !cmd, let start = cmdDownAt {
            cmdDownAt = nil
            // A tap is a quick press and release with nothing in between.
            if tapClean, time - start < 0.3 {
                waiting = waiting == .none ? .leader : .none
            }
        } else {
            tapClean = false
        }
    }

    // A click while ⌘ is down means it wasn't a tap.
    mutating func otherInput() { tapClean = false }

    mutating func key(_ key: String, cmdOnly: Bool) -> KeyResult {
        tapClean = false
        switch waiting {
        case .split:
            waiting = .none
            return Self.direction(key).map { .perform(.split($0)) } ?? .eat
        case .go:
            waiting = .none
            return Int(key).map { .perform(.goToPane($0)) } ?? .eat
        case .leader:
            // Any key ends the leader, so unknown keys cancel.
            waiting = .none
            return command(key, held: false) ?? .eat
        case .none:
            guard cmdOnly else { return .pass }
            return command(key, held: true) ?? .pass
        }
    }

    private mutating func command(_ key: String, held: Bool) -> KeyResult? {
        if let direction = Self.direction(key) { return .perform(.focus(direction)) }
        if let n = Int(key), (1...9).contains(n) { return .perform(.goToWorkspace(n)) }
        switch key {
        case "s": waiting = .split
        case "g": waiting = .go
        case "w": return .perform(.close)
        case "t": return .perform(.newWorkspace)
        // Tap only: held keys stay off macOS shortcuts we don't replace on purpose.
        case "r" where !held: return .perform(.renameWorkspace)
        default: return nil
        }
        return .eat
    }

    private static func direction(_ key: String) -> Direction? {
        switch key {
        case "h": .left
        case "j": .down
        case "k": .up
        case "l": .right
        default: nil
        }
    }
}
