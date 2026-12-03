import Foundation
import Testing
@testable import Saltty

@Test func bareHostGetsHttps() {
    #expect(browserURL(from: "example.com/a")?.absoluteString == "https://example.com/a")
}

@Test func localhostGetsHttp() {
    #expect(browserURL(from: "localhost:3000")?.absoluteString == "http://localhost:3000")
}

@Test func fullURLIsKept() {
    #expect(browserURL(from: " https://example.com ")?.absoluteString == "https://example.com")
}

@Test func emptyOrSpacedTextIsNotAURL() {
    #expect(browserURL(from: "") == nil)
    #expect(browserURL(from: "not a url") == nil)
}

@Test func homeBecomesTilde() {
    let home = NSHomeDirectory()
    #expect(abbreviatingHome(home) == "~")
    #expect(abbreviatingHome(home + "/dev/x") == "~/dev/x")
    #expect(abbreviatingHome("/tmp") == "/tmp")
}

@Test func headerShowsOnlyWithSplits() {
    #expect(PaneHeaderView.height(paneCount: 1) == 0)
    #expect(PaneHeaderView.height(paneCount: 2) > 0)
}
