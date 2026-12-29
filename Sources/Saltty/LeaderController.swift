import Foundation

enum LeaderAction: Equatable {
    case focus(Direction)
    case split(Direction)
    case resize(Direction, big: Bool)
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
    case maximize
    case undoLayout
    case redoLayout
    case reopenClosed
    case nextWaiting
    case jumpBack
    case worktrees
    case review
    // Every tab as a live card.
    case mission
    case palette
    // A worktree, tab and agent for one task.
    case task
    case rewind
    case browser(BrowserCommand)
}

enum BrowserCommand: Equatable {
    case reload, back, forward, newTab, closeTab, address, find
    // 1 in, -1 out, 0 back to normal.
    case zoom(Int)
    // -1 or 1, wrapping around.
    case stepTab(Int)
    case showTools, hideTools, tool(MarkupTool), color, width, undo, redo, clear, send
}

// saltty's keys: hold ⌘ and type, or tap ⌘ alone and then type. Same letters both ways.
struct LeaderController {
    enum Waiting { case none, leader, split, resize, move, go, layout, browser, paint }
    enum KeyResult { case pass, eat, perform(LeaderAction) }
    // An action starting with "+" opens more keys.
    struct Hint { let key: String, action: String }

    private(set) var waiting = Waiting.none
    private var cmdDownAt: TimeInterval?
    private var tapClean = false
    // Whether the tab has a browser pane, and whether it is the focused one.
    var hasBrowser = false
    var inBrowser = false
    // ⌘t in a browser pane opens a browser tab, not a saltty tab.
    var browserNewTab = true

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
            guard let direction = Self.direction(key.lowercased()) else {
                waiting = .none
                return .eat
            }
            return .perform(.resize(direction, big: shift))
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
            if key.lowercased() == "u" { return .perform(shift ? .redoLayout : .undoLayout) }
            return Self.layout(key).map { .perform(.layout($0)) } ?? .eat
        case .browser:
            // h/j/k/l and zoom repeat.
            if let command = Self.browserStep(key) ?? Self.zoom(key) { return .perform(.browser(command)) }
            waiting = key == "p" ? .paint : .none
            return Self.browser(key).map { .perform(.browser($0)) } ?? .eat
        case .paint:
            guard let command = Self.paint(key) else {
                waiting = .none
                return .eat
            }
            // Color, width and history stay, to repeat them.
            if ![.color, .width, .undo, .redo, .clear].contains(command) { waiting = .none }
            return .perform(.browser(command))
        case .leader:
            // Any key ends the leader, so unknown keys cancel.
            waiting = .none
            return command(key, held: false) ?? .eat
        case .none:
            // ⌘⇧ + h/j/k/l splits directly, like ⌘S then h/j/k/l.
            if cmdShift, key.lowercased() == "t" { return .perform(.reopenClosed) }
            // ⌘+ is ⌘⇧= on most layouts.
            if cmdShift, inBrowser, let zoom = Self.zoom(key) { return .perform(.browser(zoom)) }
            if cmdShift { return Self.direction(key.lowercased()).map { .perform(.split($0)) } ?? .pass }
            guard cmdOnly else { return .pass }
            return command(key, held: true) ?? .pass
        }
    }

    private mutating func command(_ key: String, held: Bool) -> KeyResult? {
        if let direction = Self.direction(key) { return .perform(.focus(direction)) }
        if let n = Int(key), (1...9).contains(n) { return .perform(.goToTab(n)) }
        if inBrowser {
            switch key {
            case "r" where held: return .perform(.browser(.reload))
            // Tapped f is still hints, and tapped o still jumps back.
            case "f" where held: return .perform(.browser(.find))
            case "o" where held: return .perform(.browser(.address))
            case "=", "+", "-", "0":
                if held, let zoom = Self.zoom(key) { return .perform(.browser(zoom)) }
            case "[": return .perform(.browser(.back))
            case "]": return .perform(.browser(.forward))
            case "w": return .perform(.browser(.closeTab))
            case "t" where browserNewTab: return .perform(.browser(.newTab))
            default: break
            }
        }
        switch key {
        case "b" where hasBrowser: waiting = .browser
        case "s": waiting = .split
        case "g": waiting = .go
        case "r" where !held: waiting = .resize
        case "m": waiting = .move
        case "e" where !held: waiting = .layout
        case "w": return .perform(.close)
        case "t": return .perform(.newTab)
        case "[": return .perform(.copyMode)
        case "n": return .perform(.newWindow)
        // Tap only: held keys stay off macOS shortcuts we don't replace on purpose.
        case "p": return .perform(held ? .palette : .pinTab)
        case " " where !held: return .perform(.mission)
        case "c" where !held: return .perform(.task)
        case "," where !held: return .perform(.renameTab)
        case "a" where !held: return .perform(.nextWaiting)
        case "o" where !held: return .perform(.jumpBack)
        case "f" where !held: return .perform(.hints)
        case "d" where !held: return .perform(.worktrees)
        case "v" where !held: return .perform(.review)
        case "u" where !held: return .perform(.rewind)
        case "x" where !held: return .perform(.maximize)
        default: return nil
        }
        return .eat
    }

    // For the which-key panel. Keep in step with `command` and `key`.
    static func hints(for waiting: Waiting, inBrowser: Bool = false) -> [Hint] {
        switch waiting {
        case .none: []
        case .leader: [
            Hint(key: "hjkl", action: "focus pane"),
            Hint(key: "w", action: inBrowser ? "close browser tab" : "close pane"),
            Hint(key: "t", action: "new tab"),
            Hint(key: "1–9", action: "go to tab"),
            Hint(key: "n", action: "new window"),
            Hint(key: ",", action: "rename tab"),
            Hint(key: inBrowser ? "[ ]" : "[", action: inBrowser ? "back / forward" : "copy mode"),
            Hint(key: "f", action: "hints"),
            Hint(key: "p", action: "pin tab"),
            Hint(key: "a", action: "next waiting agent"),
            Hint(key: "o", action: "back"),
            Hint(key: "d", action: "worktrees"),
            Hint(key: "v", action: "review changes"),
            Hint(key: "space", action: "mission control"),
            Hint(key: "c", action: "new agent task"),
            Hint(key: "⌘p", action: "find anything"),
            Hint(key: "u", action: "rewind"),
            Hint(key: "x", action: "maximize pane"),
            Hint(key: "s", action: "+split"),
            Hint(key: "r", action: "+resize pane"),
            Hint(key: "g", action: "+go to pane"),
            Hint(key: "m", action: "+move"),
            Hint(key: "e", action: "+layout"),
            Hint(key: "b", action: "+browser"),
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
            Hint(key: "⇧hjkl", action: "bigger steps"),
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
            Hint(key: "u", action: "undo"),
            Hint(key: "⇧u", action: "redo"),
        ]
        case .browser: [
            Hint(key: "r", action: "reload"),
            Hint(key: "hl", action: "back / forward"),
            Hint(key: "jk", action: "next / previous tab"),
            Hint(key: "t", action: "new tab"),
            Hint(key: "w", action: "close tab"),
            Hint(key: "o", action: "open address"),
            Hint(key: "f", action: "find in page"),
            Hint(key: "+ - 0", action: "zoom"),
            Hint(key: "p", action: "+paint"),
        ]
        case .paint: [
            Hint(key: "s", action: "pick element"),
            Hint(key: "d", action: "draw"),
            Hint(key: "b", action: "box"),
            Hint(key: "t", action: "text"),
            Hint(key: "a", action: "crop to an area"),
            Hint(key: "c", action: "color"),
            Hint(key: "w", action: "line width"),
            Hint(key: "u", action: "undo"),
            Hint(key: "r", action: "redo"),
            Hint(key: "x", action: "clear"),
            Hint(key: "⏎", action: "add to chat"),
            Hint(key: "h", action: "hide tools"),
        ]
        }
    }

    private static func browserStep(_ key: String) -> BrowserCommand? {
        switch key {
        case "h": .back
        case "l": .forward
        case "j": .stepTab(1)
        case "k": .stepTab(-1)
        default: nil
        }
    }

    private static func zoom(_ key: String) -> BrowserCommand? {
        switch key {
        case "+", "=": .zoom(1)
        case "-": .zoom(-1)
        case "0": .zoom(0)
        default: nil
        }
    }

    private static func browser(_ key: String) -> BrowserCommand? {
        switch key {
        case "r": .reload
        case "t": .newTab
        case "w": .closeTab
        case "o": .address
        case "f": .find
        case "p": .showTools
        default: nil
        }
    }

    private static func paint(_ key: String) -> BrowserCommand? {
        switch key {
        case "s": .tool(.pick)
        case "d": .tool(.pen)
        case "b": .tool(.box)
        case "t": .tool(.text)
        case "a": .tool(.area)
        case "c": .color
        case "w": .width
        case "u": .undo
        case "r": .redo
        case "x": .clear
        case "\r": .send
        case "h": .hideTools
        default: nil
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
