import Foundation
import Testing
@testable import Saltty

@Test @MainActor func historyMatchesByAddressThenVisits() {
    let history = History(file: nil)
    let old = Date(timeIntervalSince1970: 0)
    history.add(URL(string: "https://www.github.com/")!, title: "GitHub", at: old)
    for _ in 0..<3 { history.add(URL(string: "https://example.com/github")!, title: "About", at: old) }
    history.add(URL(string: "file:///tmp/github.html")!, title: "local")
    #expect(history.visits.count == 2)
    #expect(history.matches("GitHub").map(\.url) == ["https://www.github.com/", "https://example.com/github"])
    #expect(history.matches("about example").map(\.count) == [3])
    #expect(history.matches("  ").isEmpty && history.matches("nope").isEmpty)
}

@Test @MainActor func historyDropsTheOldest() {
    let history = History(file: nil)
    for i in 0...History.limit {
        history.add(URL(string: "https://example.com/\(i)")!, title: "", at: Date(timeIntervalSince1970: Double(i)))
    }
    #expect(history.visits.count == History.limit)
    #expect(history.visits.first?.url == "https://example.com/1")
}
