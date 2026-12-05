import Testing
@testable import Saltty

private func pages(_ args: [String]) -> [String]? {
    OpenShim.pages(args, cwd: "/site", exists: { ["/site/index.html", "/site/notes.pdf"].contains($0) })
}

@Test func openSendsPagesToThePane() {
    #expect(pages(["http://localhost:3000"]) == ["http://localhost:3000"])
    #expect(pages(["https://a.org", "HTTPS://B.org/x"]) == ["https://a.org", "HTTPS://B.org/x"])
    #expect(pages(["index.html"]) == ["file:///site/index.html"])
    #expect(pages(["file:///x/report.htm"]) == ["file:///x/report.htm"])
    #expect(pages(["notes.pdf"]) == ["file:///site/notes.pdf"])
}

@Test func openLeavesEverythingElseToMacOS() {
    #expect(pages([]) == nil)
    #expect(pages(["-a", "Safari", "https://a.org"]) == nil)
    #expect(pages(["."]) == nil)
    #expect(pages(["main.swift"]) == nil)
    #expect(pages(["missing.html"]) == nil)
    #expect(pages(["https://a.org", "README.md"]) == nil)
    #expect(pages(["mailto:a@b.c"]) == nil)
}
