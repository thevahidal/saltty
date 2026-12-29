import AppKit
import Testing
@testable import Saltty

@Test func cmdShiftLetterSplits() {
    var leader = LeaderController()
    for (key, direction) in [("H", Direction.left), ("J", .down), ("K", .up), ("L", .right)] {
        guard case .perform(.split(let d)) = leader.key(key, cmdOnly: false, cmdShift: true) else {
            Issue.record("\(key) did not split")
            continue
        }
        #expect(d == direction)
    }
}

@Test func cmdShiftOtherKeyPasses() {
    var leader = LeaderController()
    guard case .pass = leader.key("W", cmdOnly: false, cmdShift: true) else {
        Issue.record("expected pass")
        return
    }
}

@Test func resizeModeRepeatsUntilAnotherKey() {
    var leader = LeaderController()
    leader.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
    leader.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
    _ = leader.key("r", cmdOnly: false)
    #expect(leader.waiting == .resize)
    for (key, direction, shift) in [("l", Direction.right, false), ("L", .right, true), ("H", .left, true), ("h", .left, false)] {
        guard case .perform(.resize(let d, let big)) = leader.key(key, cmdOnly: false, shift: shift) else { Issue.record("\(key) did not resize"); return }
        #expect(d == direction)
        #expect(big == shift)
        #expect(leader.waiting == .resize)
    }
    _ = leader.key("\u{1b}", cmdOnly: false)
    #expect(leader.waiting == .none)
}

@Test func dOpensWorktreesOnlyAfterATap() {
    var held = LeaderController()
    guard case .pass = held.key("d", cmdOnly: true) else { Issue.record("held ⌘d should pass"); return }
    var tapped = LeaderController()
    tapped.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
    tapped.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
    guard case .perform(.worktrees) = tapped.key("d", cmdOnly: false) else { Issue.record("tap d should open worktrees"); return }
}

@Test func moveModeRepeatsUntilAnotherKey() {
    var leader = LeaderController()
    leader.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
    leader.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
    _ = leader.key("m", cmdOnly: false)
    #expect(leader.waiting == .move)
    for (key, offset) in [("l", 1), ("l", 1), ("h", -1)] {
        guard case .perform(.moveTab(let moved)) = leader.key(key, cmdOnly: false, shift: true) else { Issue.record("\(key) did not move"); return }
        #expect(moved == offset)
        #expect(leader.waiting == .move)
    }
    for (key, direction) in [("h", Direction.left), ("j", .down), ("k", .up), ("l", .right)] {
        guard case .perform(.movePane(let d)) = leader.key(key, cmdOnly: false) else { Issue.record("\(key) did not move"); return }
        #expect(d == direction)
        #expect(leader.waiting == .move)
    }
    _ = leader.key("x", cmdOnly: false)
    #expect(leader.waiting == .none)
}

@Test func nOpensAWindowAndTappedCommaRenames() {
    var leader = LeaderController()
    guard case .perform(.newWindow) = leader.key("n", cmdOnly: true) else { Issue.record("held ⌘n should open a window"); return }
    leader.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
    leader.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
    guard case .perform(.newWindow) = leader.key("n", cmdOnly: false) else { Issue.record("tapped n should open a window"); return }
    leader.modifiersChanged(cmdOnly: true, cmd: true, at: 1)
    leader.modifiersChanged(cmdOnly: false, cmd: false, at: 1.1)
    guard case .perform(.renameTab) = leader.key(",", cmdOnly: false) else { Issue.record("tapped , should rename"); return }
}

@Test func moveModeSendsThePaneToAWindow() {
    for (key, window) in [("2", 2), ("n", nil)] as [(String, Int?)] {
        var leader = LeaderController()
        leader.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
        leader.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
        _ = leader.key("m", cmdOnly: false)
        guard case .perform(.movePaneToWindow(let target)) = leader.key(key, cmdOnly: false) else { Issue.record("\(key) did not move"); return }
        #expect(target == window)
        #expect(leader.waiting == .none)
    }
}

@Test func moveModeSendsTheTabToAWindow() {
    for (key, window) in [("2", 2), ("n", nil)] as [(String, Int?)] {
        var leader = LeaderController()
        leader.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
        leader.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
        _ = leader.key("m", cmdOnly: false)
        guard case .perform(.moveTabToWindow(let target)) = leader.key(key, cmdOnly: false, shift: true) else { Issue.record("\(key) did not move"); return }
        #expect(target == window)
        #expect(leader.waiting == .none)
    }
}

@Test func eThenALetterPicksALayoutOnce() {
    for (key, expected) in [("e", PaneLayout.even), ("g", .grid), ("c", .columns), ("r", .rows), ("m", .main)] {
        var leader = LeaderController()
        leader.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
        leader.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
        _ = leader.key("e", cmdOnly: false)
        guard case .perform(.layout(let layout)) = leader.key(key, cmdOnly: false) else { Issue.record("\(key) did nothing"); return }
        #expect(layout == expected)
        #expect(leader.waiting == .none)
    }
    var undo = LeaderController()
    undo.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
    undo.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
    _ = undo.key("e", cmdOnly: false)
    guard case .perform(.undoLayout) = undo.key("u", cmdOnly: false) else { Issue.record("u did not undo"); return }
    var redo = LeaderController()
    redo.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
    redo.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
    _ = redo.key("e", cmdOnly: false)
    guard case .perform(.redoLayout) = redo.key("U", cmdOnly: false, shift: true) else { Issue.record("⇧u did not redo"); return }
    var held = LeaderController()
    guard case .pass = held.key("e", cmdOnly: true) else { Issue.record("held ⌘e should pass"); return }
}

// Assumes the machine running the tests can type Latin with ⌘ on a QWERTY layout.
@Test func nonLatinKeysReadAsLatin() throws {
    let event = try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        characters: "ه", charactersIgnoringModifiers: "ه", isARepeat: false, keyCode: 4
    ))
    #expect(event.shortcutCharacters(event.characters) == "h")
    #expect(event.shortcutCharacters("x") == "x")
}

@Test func bNeedsABrowserPane() {
    var leader = LeaderController()
    guard case .pass = leader.key("b", cmdOnly: true) else { Issue.record("⌘b should pass"); return }
    leader.hasBrowser = true
    _ = leader.key("b", cmdOnly: true)
    #expect(leader.waiting == .browser)
    for key in ["j", "j", "h"] {
        guard case .perform(.browser) = leader.key(key, cmdOnly: false) else { Issue.record("\(key) did nothing"); return }
        #expect(leader.waiting == .browser)
    }
    _ = leader.key("p", cmdOnly: false)
    #expect(leader.waiting == .paint)
    guard case .perform(.browser(.color)) = leader.key("c", cmdOnly: false) else { Issue.record("c did nothing"); return }
    #expect(leader.waiting == .paint)
    guard case .perform(.browser(.tool(.box))) = leader.key("b", cmdOnly: false) else { Issue.record("b did nothing"); return }
    #expect(leader.waiting == .none)
}

@Test func focusedBrowserTakesItsOwnKeys() {
    var leader = LeaderController()
    guard case .pass = leader.key("r", cmdOnly: true) else { Issue.record("⌘r should pass"); return }
    leader.hasBrowser = true
    leader.inBrowser = true
    for (key, command) in [("r", BrowserCommand.reload), ("[", .back), ("]", .forward), ("w", .closeTab),
                           ("f", .find), ("o", .address), ("=", .zoom(1)), ("-", .zoom(-1)), ("0", .zoom(0))] {
        guard case .perform(.browser(let got)) = leader.key(key, cmdOnly: true) else { Issue.record("⌘\(key) did nothing"); return }
        #expect(got == command)
    }
    // Tapped r is still resize.
    leader.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
    leader.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
    _ = leader.key("r", cmdOnly: false)
    #expect(leader.waiting == .resize)
}

@Test func cmdTOpensABrowserTabOnlyInABrowserPane() {
    var leader = LeaderController()
    guard case .perform(.newTab) = leader.key("t", cmdOnly: true) else { Issue.record("⌘t should open a saltty tab"); return }
    leader.inBrowser = true
    guard case .perform(.browser(.newTab)) = leader.key("t", cmdOnly: true) else { Issue.record("⌘t should open a browser tab"); return }
    leader.browserNewTab = false
    guard case .perform(.newTab) = leader.key("t", cmdOnly: true) else { Issue.record("off: ⌘t should open a saltty tab"); return }
}

@Test func cmdShiftTReopensTheLastClosed() {
    var leader = LeaderController()
    guard case .perform(.reopenClosed) = leader.key("T", cmdOnly: false, cmdShift: true) else { Issue.record("⌘⇧T did nothing"); return }
}

@Test func cmdPlusZoomsOnlyInABrowserPane() {
    var leader = LeaderController()
    guard case .pass = leader.key("+", cmdOnly: false, cmdShift: true) else { Issue.record("⌘+ should pass"); return }
    guard case .pass = leader.key("f", cmdOnly: true) else { Issue.record("⌘f should pass"); return }
    leader.inBrowser = true
    guard case .perform(.browser(.zoom(1))) = leader.key("+", cmdOnly: false, cmdShift: true) else { Issue.record("⌘+ did nothing"); return }
    // Tapped f is still hints.
    leader.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
    leader.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
    guard case .perform(.hints) = leader.key("f", cmdOnly: false) else { Issue.record("f should be hints"); return }
}

@Test func vOpensTheReviewOnlyAfterATap() {
    var held = LeaderController()
    guard case .pass = held.key("v", cmdOnly: true) else { Issue.record("held ⌘v is paste"); return }
    var tapped = LeaderController()
    tapped.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
    tapped.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
    guard case .perform(.review) = tapped.key("v", cmdOnly: false) else { Issue.record("v did not open the review"); return }
}

@Test func heldMOpensMoveMode() {
    var leader = LeaderController()
    guard case .eat = leader.key("m", cmdOnly: true) else { Issue.record("held ⌘m should open move mode"); return }
    guard case .perform(.movePane(.right)) = leader.key("l", cmdOnly: true) else { Issue.record("l did not move the pane"); return }
    guard case .perform(.moveTab(1)) = leader.key("l", cmdOnly: false, cmdShift: true, shift: true) else { Issue.record("⇧l did not move the tab"); return }
    #expect(leader.waiting == .move)
}

@Test func xMaximizesOnlyAfterATap() {
    var held = LeaderController()
    guard case .pass = held.key("x", cmdOnly: true) else { Issue.record("held ⌘x is cut"); return }
    var tapped = LeaderController()
    tapped.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
    tapped.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
    guard case .perform(.maximize) = tapped.key("x", cmdOnly: false) else { Issue.record("x did not maximize"); return }
}
