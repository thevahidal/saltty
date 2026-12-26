import Foundation
import Testing
@testable import Saltty

@Test @MainActor func waitingAgentsComeFirst() {
    #expect(MissionControl.order([nil, .running, .done, .waiting, nil, .waiting]) == [3, 5, 2, 0, 1, 4])
}

@Test @MainActor func missionCardsFillTheWindow() {
    let size = CGSize(width: 1600, height: 1000)
    #expect([1, 2, 4, 5, 9].map { MissionControl.columns(for: $0, in: size, gap: 18) } == [1, 2, 2, 3, 3])
}

@Test @MainActor func paletteFindsEveryWordAndPutsPrefixesFirst() {
    let rows = ["New tab", "Close tab", "tab colors"].map { PaletteRow(title: $0, detail: "x") {} }
    #expect(paletteMatches(rows, "tab").map(\.title) == ["tab colors", "New tab", "Close tab"])
    #expect(paletteMatches(rows, "tab new").map(\.title) == ["New tab"])
}

@Test func missionPaletteAndTaskKeys() {
    func tap(_ key: String) -> LeaderAction? {
        var leader = LeaderController()
        leader.modifiersChanged(cmdOnly: true, cmd: true, at: 0)
        leader.modifiersChanged(cmdOnly: false, cmd: false, at: 0.1)
        if case .perform(let action) = leader.key(key, cmdOnly: false) { return action }
        return nil
    }
    #expect(tap(" ") == .mission)
    #expect(tap("c") == .task)
    #expect(tap("p") == .pinTab)
    var held = LeaderController()
    guard case .perform(.palette) = held.key("p", cmdOnly: true) else { Issue.record("held ⌘p"); return }
    // ⌘c is copy.
    guard case .pass = held.key("c", cmdOnly: true) else { Issue.record("held ⌘c"); return }
}
