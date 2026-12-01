import Foundation
import Testing
@testable import Saltty

@Test func tabSpecRoundTrips() throws {
    let spec = TabSpec(name: "api", layout: .split(
        axis: .horizontal,
        first: .pane(cwd: "/tmp", command: "claude --continue"),
        second: .split(axis: .vertical, first: .pane(cwd: nil, command: nil), second: .pane(cwd: "/", command: nil))
    ))
    let data = try JSONEncoder().encode(SessionSpec(tabs: [spec], current: 0))
    #expect(try JSONDecoder().decode(SessionSpec.self, from: data) == SessionSpec(tabs: [spec], current: 0))
}

@Test func missingKeysDecodeAsNil() throws {
    let json = #"{"name":null,"layout":{"pane":{}}}"#
    let spec = try JSONDecoder().decode(TabSpec.self, from: Data(json.utf8))
    #expect(spec.layout == .pane(cwd: nil, command: nil))
}
