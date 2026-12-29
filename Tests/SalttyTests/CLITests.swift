import Foundation
import Testing
@testable import Saltty

@Test func requestRoundTrip() throws {
    let request = Request(cmd: "split", pane: 3, args: ["direction": "right"])
    let data = try JSONEncoder().encode(request)
    #expect(try JSONDecoder().decode(Request.self, from: data) == request)
}

@Test func requestWithoutArgsDecodes() throws {
    let request = try JSONDecoder().decode(Request.self, from: Data(#"{"cmd":"ping"}"#.utf8))
    #expect(request == Request(cmd: "ping"))
}

@Test func parseSplitWithCommand() throws {
    let request = try CLI.parse(["split", "right", "--cwd", "/tmp", "--", "htop", "-d", "5"], pane: 2)
    #expect(request.pane == 2)
    #expect(request.args == ["direction": "right", "cwd": "/tmp", "command": "htop -d 5"])
}

@Test func parsePaneOverride() throws {
    let request = try CLI.parse(["send-keys", "--pane", "4", "--enter", "ls"], pane: 1)
    #expect(request.pane == 4)
    #expect(request.args == ["text": "ls", "enter": "1"])
}

@Test func parseFocusAndNav() throws {
    #expect(try CLI.parse(["focus", "left"], pane: 2).args == ["direction": "left"])
    #expect(try CLI.parse(["nav", "on"], pane: 2).args == ["nav": "on"])
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["nav", "maybe"], pane: 2) }
}

@Test func parseRejectsMissingArgument() {
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["set-status"], pane: 1) }
}

@Test func nonCommandStartsTheApp() {
    #expect(CLI.run([], environment: [:]) == nil)
    #expect(CLI.run(["-e", "x"], environment: [:]) == nil)
}

@Test func commandOutsideSaltty() {
    #expect(CLI.run(["ping"], environment: [:]) == 1)
}

@Test func browserOpenParsesAndFixesUrls() throws {
    let request = try CLI.parse(["browser", "open", "localhost:3000/x", "--split", "down"], pane: 2)
    #expect(request == Request(cmd: "browser", pane: 2, args: ["action": "open", "url": "http://localhost:3000/x", "split": "down"]))
    #expect(CLI.browserURL("example.com")?.absoluteString == "https://example.com")
    #expect(CLI.browserURL("file:///tmp/a.html")?.absoluteString == "file:///tmp/a.html")
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["browser", "go", "x"], pane: nil) }
}

@Test func browserActionsParse() throws {
    #expect(try CLI.parse(["browser", "fill", "e4", "hi there"], pane: 1).args == ["action": "fill", "target": "e4", "text": "hi there"])
    #expect(try CLI.parse(["browser", "click", "#go", "--pane", "9"], pane: 1) == Request(cmd: "browser", pane: 9, args: ["action": "click", "target": "#go"]))
    #expect(try CLI.parse(["browser", "eval", "document.title"], pane: 1).args["code"] == "document.title")
    #expect(try CLI.parse(["browser", "screenshot", "/tmp/a.png"], pane: 1).args["path"] == "/tmp/a.png")
    #expect(try CLI.parse(["panes"], pane: 1) == Request(cmd: "panes", pane: 1))
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["browser", "fill", "e4"], pane: 1) }
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["browser", "snapshot", "x"], pane: 1) }
}

@Test func worktreesParses() throws {
    #expect(try CLI.parse(["worktrees"], pane: 1) == Request(cmd: "worktrees", pane: 1))
}

@Test func browserInputParses() throws {
    #expect(try CLI.parse(["browser", "drag", "e3", "40,80"], pane: 1).args == ["action": "drag", "from": "e3", "to": "40,80"])
    #expect(try CLI.parse(["browser", "hover", "#go"], pane: 1).args == ["action": "hover", "target": "#go"])
    #expect(try CLI.parse(["browser", "press", "Enter"], pane: 1).args == ["action": "press", "key": "Enter"])
    #expect(try CLI.parse(["browser", "scroll", "up", "120"], pane: 1).args == ["action": "scroll", "dx": "0", "dy": "-120"])
    #expect(try CLI.parse(["browser", "scroll", "right"], pane: 1).args == ["action": "scroll", "dx": "500", "dy": "0"])
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["browser", "scroll", "sideways"], pane: 1) }
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["browser", "drag", "e3"], pane: 1) }
}

@Test func browserLogFiltersParse() throws {
    #expect(try CLI.parse(["browser", "console", "--grep", "error|warn"], pane: 1).args == ["action": "console", "grep": "error|warn"])
    #expect(try CLI.parse(["browser", "network"], pane: 1).args == ["action": "network"])
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["browser", "network", "--grep"], pane: 1) }
}

@Test func browserOpenTakesExistingFiles() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data("{}".utf8).write(to: folder.appending(path: "a b.json"))
    let url = CLI.fileURL("a b.json", cwd: folder.path)
    #expect(url?.isFileURL == true)
    #expect(url?.lastPathComponent == "a b.json")
    #expect(CLI.fileURL("missing.json", cwd: folder.path) == nil)
    #expect(CLI.fileURL("example.com", cwd: folder.path) == nil)
}

@Test func browserTabCommandsParse() throws {
    #expect(try CLI.parse(["browser", "open", "https://a.org", "--replace"], pane: 1).args["replace"] == "1")
    #expect(try CLI.parse(["browser", "open", "https://a.org", "--new"], pane: 1).args["new"] == "1")
    #expect(try CLI.parse(["browser", "switch", "2"], pane: 1).args == ["action": "switch", "tab": "2"])
    #expect(try CLI.parse(["browser", "close"], pane: 1).args == ["action": "close"])
    #expect(try CLI.parse(["browser", "back"], pane: 1).args == ["action": "back"])
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["browser", "switch", "x"], pane: 1) }
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["browser", "tabs", "1"], pane: 1) }
}

@Test func resizeParses() throws {
    #expect(try CLI.parse(["resize", "--pane", "3", "--width", "60%", "--height", "40"], pane: 1) == Request(cmd: "resize", pane: 3, args: ["width": "60", "height": "40"]))
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["resize"], pane: 1) }
}

@Test func moveAndEvenParse() throws {
    #expect(try CLI.parse(["move", "down", "--pane", "5", "--to", "3"], pane: 1) == Request(cmd: "move", pane: 5, args: ["direction": "down", "to": "3"]))
    #expect(try CLI.parse(["even"], pane: 1) == Request(cmd: "even", pane: 1))
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["move", "down"], pane: 1) }
}

@Test func closeTargetsTheCallerUnlessGivenAPane() throws {
    #expect(try CLI.parse(["close"], pane: 3).pane == 3)
    #expect(try CLI.parse(["close", "--pane", "5"], pane: 3).pane == 5)
}

@Test func mirrorNeedsOneProgram() throws {
    #expect(try CLI.parse(["mirror", "/tmp/x/../Saltty"], pane: 1).args["path"] == "/tmp/Saltty")
    #expect(throws: CLI.ParseError.self) { try CLI.parse(["mirror"], pane: 1) }
}
