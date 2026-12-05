import Foundation
import Testing
@testable import Saltty

@Test func tabSpecRoundTrips() throws {
    let spec = TabSpec(name: "api", layout: .split(
        axis: .horizontal,
        first: .pane(cwd: "/tmp", command: "claude --continue"),
        second: .split(axis: .vertical, first: .pane(cwd: nil, command: nil), second: .pane(cwd: "/", command: nil))
    ))
    let session = SessionSpec(windows: [WindowSpec(tabs: [spec], current: 0, frame: "0 0 900 600 0 0 1440 900 ")])
    let data = try JSONEncoder().encode(session)
    #expect(try JSONDecoder().decode(SessionSpec.self, from: data) == session)
}

@Test func missingKeysDecodeAsNil() throws {
    let json = #"{"name":null,"layout":{"pane":{}}}"#
    let spec = try JSONDecoder().decode(TabSpec.self, from: Data(json.utf8))
    #expect(spec.layout == .pane(cwd: nil, command: nil))
}

@Test func browserPanesRoundTripAndOldFilesStillLoad() throws {
    let layout = LayoutSpec.split(axis: .horizontal, first: .pane(cwd: "/r", command: nil), second: .browser(url: "https://x.org"))
    let data = try JSONEncoder().encode(TabSpec(name: nil, layout: layout))
    #expect(try JSONDecoder().decode(TabSpec.self, from: data).layout == layout)
    let old = #"{"layout":{"pane":{"cwd":"/r"}}}"#
    #expect(try JSONDecoder().decode(TabSpec.self, from: Data(old.utf8)).layout == .pane(cwd: "/r", command: nil))
}

@Test func tabsMoveOnlyWithinTheirGroup() {
    let pinned = [true, true, false, false]
    #expect(clampedMove(of: 0, to: -1, pinned: pinned) == 0)
    #expect(clampedMove(of: 0, to: 3, pinned: pinned) == 1)
    #expect(clampedMove(of: 3, to: 0, pinned: pinned) == 2)
    #expect(clampedMove(of: 2, to: 3, pinned: pinned) == 3)
    #expect(clampedMove(of: 3, to: 4, pinned: pinned) == 3)
}

@Test func pinnedTabsFollowTheSavedOrder() {
    #expect(TabStore.ordered(["api", "new", "web", "also"], by: ["web", "gone", "api"]) == ["web", "api", "also", "new"])
    #expect(TabStore.ordered(["b", "a"], by: []) == ["a", "b"])
}

@Test func browserTabsRoundTripAndOldBrowserPanesStillLoad() throws {
    let layout = LayoutSpec.browser(url: "https://b.org", tabs: ["https://a.org", "https://b.org"], current: 1)
    let data = try JSONEncoder().encode(TabSpec(name: nil, layout: layout))
    #expect(try JSONDecoder().decode(TabSpec.self, from: data).layout == layout)
    let old = #"{"layout":{"browser":{"url":"https://x.org"}}}"#
    #expect(try JSONDecoder().decode(TabSpec.self, from: Data(old.utf8)).layout == .browser(url: "https://x.org"))
}

@Test func oldSessionsOpenAsOneWindow() throws {
    let old = #"{"current":1,"tabs":[{"layout":{"pane":{"cwd":"/tmp"}}}]}"#
    let session = try JSONDecoder().decode(SessionSpec.self, from: Data(old.utf8))
    #expect(session.windows == [WindowSpec(tabs: [TabSpec(layout: .pane(cwd: "/tmp", command: nil))], current: 1)])
}

@Test func tabsFromAnotherWindowKeepTheirGroup() {
    let pinned = [true, false, false]
    #expect(insertionIndex(.max, pinned: true, among: pinned) == 1)
    #expect(insertionIndex(.max, pinned: false, among: pinned) == 3)
    #expect(insertionIndex(0, pinned: false, among: pinned) == 1)
    #expect(insertionIndex(2, pinned: false, among: pinned) == 2)
    #expect(insertionIndex(0, pinned: false, among: []) == 0)
}
