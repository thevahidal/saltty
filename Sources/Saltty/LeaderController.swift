import Foundation

enum LeaderAction {
    case focus(Direction)
    case split(Direction)
    case resize(Direction)
    case movePane(Direction)
    case moveTab(Int)
    // nil is a new window.
    case movePaneToWindow(Int?)
    case moveTabToWindow(Int?)
    case goToPane(Int)
    case close
    case newTab
    case newWindow
    case goToTab(Int)
    case renameTab
    case copyMode
    case hints
    case pinTab
    case layout(PaneLayout)
    case nextWaiting
    case jumpBack
    case worktrees
}

// saltty's keys: hold ⌘ and type, or tap ⌘ alone and then type. Same letters both ways.
struct LeaderController {
    enum Waiting { case none, leader, split, resize, move, go, layout }
    enum KeyResult { case pass, eat, perform(LeaderAction) }
    // An action starting with "+" opens more keys.
    struct Hint { let key: String, action: String }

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

    mutating func reset() {
        waiting = .none
        cmdDownAt = nil
        tapClean = false
    }

    // A click while ⌘ is down means it wasn't a tap.
    mutating func otherInput() { tapClean = false }

    mutating func key(_ key: String, cmdOnly: Bool, cmdShift: Bool = false, shift: Bool = false) -> KeyResult {
        tapClean = false
        switch waiting {
        case .split:
            waiting = .none
            return Self.direction(key).map { .perform(.split($0)) } ?? .eat
        case .resize:
            // Stays in resize mode until a key that isn't h/j/k/l.
            guard let direction = Self.direction(key) else {
                waiting = .none
                return .eat
            }
            return .perform(.resize(direction))
        case .move:
            // Plain keys move the pane, ⇧ moves the tab. h/j/k/l repeat.
            if shift {
                if key == "h" { return .perform(.moveTab(-1)) }
                if key == "l" { return .perform(.moveTab(1)) }
            } else if let direction = Self.direction(key) {
                return .perform(.movePane(direction))
            }
            waiting = .none
            if key == "n" { return .perform(shift ? .moveTabToWindow(nil) : .movePaneToWindow(nil)) }
            return Int(key).map { .perform(shift ? .moveTabToWindow($0) : .movePaneToWindow($0)) } ?? .eat
        case .go:
            waiting = .none
            return Int(key).map { .perform(.goToPane($0)) } ?? .eat
        case .layout:
            waiting = .none
            return Self.layout(key).map { .perform(.layout($0)) } ?? .eat
        case .leader:
            // Any key ends the leader, so unknown keys cancel.
            waiting = .none
            return command(key, held: false) ?? .eat
        case .none:
            // ⌘⇧ + h/j/k/l splits directly, like ⌘S then h/j/k/l.
            if cmdShift { return Self.direction(key.lowercased()).map { .perform(.split($0)) } ?? .pass }
            guard cmdOnly else { return .pass }
            return command(key, held: true) ?? .pass
        }
    }

    private mutating func command(_ key: String, held: Bool) -> KeyResult? {
        if let direction = Self.direction(key) { return .perform(.focus(direction)) }
        if let n = Int(key), (1...9).contains(n) { return .perform(.goToTab(n)) }
        switch key {
        case "s": waiting = .split
        case "g": waiting = .go
        case "r" where !held: waiting = .resize
        case "m" where !held: waiting = .move
        case "e" where !held: waiting = .layout
        case "w": return .perform(.close)
        case "t": return .perform(.newTab)
        case "[": return .perform(.copyMode)
        case "n": return .perform(.newWindow)
        // Tap only: held keys stay off macOS shortcuts we don't replace on purpose.
        case "p" where !held: return .perform(.pinTab)
        case "," where !held: return .perform(.renameTab)
        case "a" where !held: return .perform(.nextWaiting)
        case "o" where !held: return .perform(.jumpBack)
        case "f" where !held: return .perform(.hints)
        case "d" where !held: return .perform(.worktrees)
        default: return nil
        }
        return .eat
    }

    // For the which-key panel. Keep in step with `command` and `key`.
    static func hints(for waiting: Waiting) -> [Hint] {
        switch waiting {
        case .none: []
        case .leader: [
            Hint(key: "hjkl", action: "focus pane"),
            Hint(key: "w", action: "close pane"),
            Hint(key: "t", action: "new tab"),
            Hint(key: "1–9", action: "go to tab"),
            Hint(key: "n", action: "new window"),
            Hint(key: ",", action: "rename tab"),
            Hint(key: "[", action: "copy mode"),
            Hint(key: "f", action: "hints"),
            Hint(key: "p", action: "pin tab"),
            Hint(key: "a", action: "next waiting agent"),
            Hint(key: "o", action: "back"),
            Hint(key: "d", action: "worktrees"),
            Hint(key: "s", action: "+split"),
            Hint(key: "r", action: "+resize pane"),
            Hint(key: "g", action: "+go to pane"),
            Hint(key: "m", action: "+move"),
            Hint(key: "e", action: "+layout"),
        ]
        case .split: [
            Hint(key: "h", action: "split left"),
            Hint(key: "j", action: "split down"),
            Hint(key: "k", action: "split up"),
            Hint(key: "l", action: "split right"),
        ]
        case .resize: [
            Hint(key: "h", action: "edge left"),
            Hint(key: "j", action: "edge down"),
            Hint(key: "k", action: "edge up"),
            Hint(key: "l", action: "edge right"),
        ]
        case .move: [
            Hint(key: "hjkl", action: "move pane"),
            Hint(key: "1–9", action: "pane to window"),
            Hint(key: "n", action: "pane to new window"),
            Hint(key: "⇧hl", action: "move tab"),
            Hint(key: "⇧1–9", action: "tab to window"),
            Hint(key: "⇧n", action: "tab to new window"),
        ]
        case .go: [Hint(key: "1–9", action: "go to pane")]
        case .layout: [
            Hint(key: "e", action: "even out"),
            Hint(key: "g", action: "grid"),
            Hint(key: "c", action: "columns"),
            Hint(key: "r", action: "rows"),
            Hint(key: "m", action: "main + stack"),
        ]
        }
    }

    private static func layout(_ key: String) -> PaneLayout? {
        switch key {
        case "e": .even
        case "g": .grid
        case "c": .columns
        case "r": .rows
        case "m": .main
        default: nil
        }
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
