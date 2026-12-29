import Foundation

// `Saltty <command>` talks to the running app through the socket and exits; it never starts the UI.
enum CLI {
    static let commands = ["ping", "set-status", "notify", "split", "focus", "nav", "resize", "move", "even", "grid", "close", "send-keys", "browser", "panes", "worktrees", "rewind", "review", "mirror"]

    static let usage = """
        usage: Saltty <command>
          set-status <running|waiting|done|clear> [--pane N]
          notify <title> [body]
          split <left|right|up|down|auto> [--pane N] [--cwd DIR] [--focus] [-- command...]
          focus <left|right|up|down> [--pane N]
                                      focus the neighbor pane, if this pane (or pane N) has focus
          nav <on|off> [--pane N]     on: the program in this pane takes ⌘h/j/k/l itself
          resize [--pane N] [--width P%] [--height P%]
                                      size a pane, as a share of the tab
          move <left|right|up|down> --to M [--pane N]
                                      put pane N on that side of pane M
          even [--pane N]             share every row and column of the tab equally
          grid [--pane N]             rearrange every pane of the tab into a near-square grid
          close [--pane N]            close this pane, or pane N, without asking
          send-keys [--pane N] [--enter] <text>
          panes                       this tab's panes: id, kind, name, place, size, cwd or url
          rewind list|show N          this tab's saved moments, or the panes' text at moment N
          worktrees                   this repo's worktrees: path, branch, clean or dirty, open tab and agent status
          review [--cwd DIR]          show what's uncommitted in this repo, for the user to keep, undo or comment on
          mirror <program>            run another build of saltty and show it live in a pane; restarts when it changes
          browser open <url|file> [--split left|right|up|down|auto] [--profile name] [--pane N]
                                      load into your tab of the browser pane, or add one; with --split a new
                                      pane beside pane N
                      [--new]         add another tab
                      [--replace]     load into the current tab
          browser tabs                browser switch <n>      browser close [n]
          browser back                browser forward
          browser snapshot            the page as text, with refs for click and fill
          browser click <ref|css>     browser fill <ref|css> <text>
          browser eval <js>           browser screenshot [file.png]
          browser drag <from> <to>    browser hover <target>
          browser press <key>         browser scroll <up|down|left|right> [pixels]
                                      <from>, <to> and <target> are a ref, a CSS selector or x,y
          browser console [--grep re] browser network [--grep re]
          browser url
          setup [--claude-dir <dir>]  show, then write: agent skill, Claude Code hooks and teammate
                                      panes, and `saltty` on PATH in saltty shells (asks first)
        """

    // Returns an exit code, or nil when the arguments aren't a CLI command and the app should start.
    static func run(_ args: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> Int32? {
        if args.first == "setup" { return setup(Array(args.dropFirst())) }
        guard let first = args.first, commands.contains(first) else { return nil }
        guard let socket = environment["SALTTY_SOCKET"] else { return fail("not running inside saltty") }
        let pane = environment["SALTTY_PANE_ID"].flatMap { Int($0) }
        var request: Request
        do { request = try parse(args, pane: pane) } catch { return fail("\(error)\n\(usage)") }
        // `--pane` replaces `pane`, so layout and browser commands need to be told who asked.
        if let pane, ["browser", "review", "panes", "resize", "move", "even", "grid"].contains(request.cmd) { request.args["caller"] = String(pane) }
        request.args["config"] = environment["CLAUDE_CONFIG_DIR"]
        if request.cmd == "set-status" { request.args["session"] = hookSessionID(readHookInput()) }
        guard let response = send(request, to: socket) else { return fail("cannot reach saltty at \(socket)") }
        guard response.ok else { return fail(response.error ?? "failed") }
        if request.cmd == "split", let id = response.pane { print(id) }
        if let text = response.text { print(text) }
        return 0
    }

    // Claude's hooks get a JSON object on stdin; its `session_id` lets a pane offer `claude --resume`.
    static func hookSessionID(_ input: Data) -> String? {
        plainSessionID((try? JSONSerialization.jsonObject(with: input) as? [String: Any])?["session_id"] as? String)
    }

    // It ends up typed into a shell, so only plain ids pass.
    static func plainSessionID(_ id: String?) -> String? {
        guard let id, !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return id
    }

    // Empty when run by hand or when nothing arrives soon.
    private static func readHookInput() -> Data {
        guard isatty(0) == 0 else { return Data() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        var fd = pollfd(fd: 0, events: Int16(POLLIN), revents: 0)
        while poll(&fd, 1, 300) > 0 {
            let count = read(0, &buffer, buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    // `setup claude` is the older name; setup now covers every agent it finds.
    private static func setup(_ args: [String]) -> Int32 {
        guard TabStore.devHome == nil else { return fail("run setup from the installed saltty, not a development one") }
        var args = args
        if args.first == "claude" { args.removeFirst() }
        var claudeDir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]
        if args.first == "--claude-dir", args.count == 2 {
            claudeDir = args[1]
            args = []
        }
        guard args.isEmpty else { return fail("usage: saltty setup [--claude-dir <folder>]") }
        return Setup.run(claudeDir: claudeDir.map { ($0 as NSString).expandingTildeInPath }) { readLine()?.lowercased().hasPrefix("y") == true }
    }

    struct ParseError: Error, CustomStringConvertible {
        let description: String
    }

    static func parse(_ args: [String], pane defaultPane: Int?) throws -> Request {
        var request = Request(cmd: args[0], pane: defaultPane)
        var positional: [String] = []
        var rest = args.dropFirst()
        while let arg = rest.popFirst() {
            switch arg {
            case "--":
                request.args["command"] = rest.joined(separator: " ")
                rest = []
            case "--pane":
                guard let value = rest.popFirst(), let id = Int(value) else { throw ParseError(description: "--pane needs a number") }
                request.pane = id
            case "--cwd":
                guard let value = rest.popFirst() else { throw ParseError(description: "--cwd needs a folder") }
                request.args["cwd"] = value
            case "--grep":
                guard let value = rest.popFirst() else { throw ParseError(description: "--grep needs a pattern") }
                request.args["grep"] = value
            case "--width", "--height":
                guard let value = rest.popFirst() else { throw ParseError(description: "\(arg) needs a percentage") }
                request.args[String(arg.dropFirst(2))] = value.hasSuffix("%") ? String(value.dropLast()) : value
            case "--to":
                guard let value = rest.popFirst(), Int(value) != nil else { throw ParseError(description: "--to needs a pane number") }
                request.args["to"] = value
            case "--focus": request.args["focus"] = "1"
            case "--enter": request.args["enter"] = "1"
            case "--new", "--new-tab": request.args["new"] = "1"
            case "--replace": request.args["replace"] = "1"
            case "--profile":
                guard let value = rest.popFirst() else { throw ParseError(description: "--profile needs a name") }
                request.args["profile"] = value
            case "--split":
                guard let value = rest.popFirst() else { throw ParseError(description: "--split needs a direction") }
                request.args["split"] = value
            default: positional.append(arg)
            }
        }
        switch request.cmd {
        case "ping":
            break
        case "set-status":
            guard positional.count == 1 else { throw ParseError(description: "set-status needs one status") }
            request.args["status"] = positional[0]
        case "notify":
            guard (1...2).contains(positional.count) else { throw ParseError(description: "notify needs a title and optional body") }
            request.args["title"] = positional[0]
            request.args["body"] = positional.dropFirst().first ?? ""
        case "split":
            guard positional.count == 1 else { throw ParseError(description: "split needs a direction") }
            request.args["direction"] = positional[0]
        case "focus":
            guard positional.count == 1 else { throw ParseError(description: "focus needs a direction") }
            request.args["direction"] = positional[0]
        case "nav":
            guard positional == ["on"] || positional == ["off"] else { throw ParseError(description: "nav needs on or off") }
            request.args["nav"] = positional[0]
        case "resize":
            guard positional.isEmpty, request.args["width"] != nil || request.args["height"] != nil else {
                throw ParseError(description: "resize needs --width, --height or both")
            }
        case "move":
            guard positional.count == 1, request.args["to"] != nil else { throw ParseError(description: "move needs a direction and --to") }
            request.args["direction"] = positional[0]
        case "send-keys":
            guard positional.count == 1 else { throw ParseError(description: "send-keys needs the text") }
            request.args["text"] = positional[0]
        case "rewind":
            guard let action = positional.first, ["list", "show"].contains(action) else { throw ParseError(description: "rewind needs list or show N") }
            request.args["action"] = action
            if action == "show" {
                guard positional.count == 2, Int(positional[1]) != nil else { throw ParseError(description: "rewind show needs a moment number") }
                request.args["n"] = positional[1]
            }
        case "review":
            guard positional.isEmpty else { throw ParseError(description: "review takes no words") }
            request.args["cwd"] = URL(filePath: request.args["cwd"] ?? ".").path
        case "mirror":
            guard positional.count == 1 else { throw ParseError(description: "mirror needs the path of a saltty program") }
            request.args["path"] = URL(filePath: positional[0]).standardizedFileURL.path
        case "browser":
            try parseBrowser(positional, into: &request)
        default:
            break
        }
        return request
    }

    private static func parseBrowser(_ words: [String], into request: inout Request) throws {
        guard let action = words.first else { throw ParseError(description: "browser needs an action") }
        let rest = Array(words.dropFirst())
        request.args["action"] = action
        func need(_ count: Int, _ what: String) throws {
            guard rest.count == count else { throw ParseError(description: "browser \(action) needs \(what)") }
        }
        switch action {
        case "open":
            try need(1, "a URL or file")
            guard let url = fileURL(rest[0]) ?? browserURL(rest[0]) else { throw ParseError(description: "not a URL: \(rest[0])") }
            request.args["url"] = url.absoluteString
        case "url", "snapshot", "console", "network", "tabs", "back", "forward":
            try need(0, "nothing else")
        case "switch", "close":
            // `close` alone means the current tab.
            if action == "close", rest.isEmpty { break }
            guard rest.count == 1, Int(rest[0]) != nil else { throw ParseError(description: "browser \(action) needs a tab number") }
            request.args["tab"] = rest[0]
        case "drag":
            try need(2, "where to start and where to end")
            (request.args["from"], request.args["to"]) = (rest[0], rest[1])
        case "hover":
            try need(1, "a ref, CSS selector or x,y")
            request.args["target"] = rest[0]
        case "press":
            try need(1, "a key such as Enter")
            request.args["key"] = rest[0]
        case "scroll":
            guard (1...2).contains(rest.count), let direction = ["up": (0, -1), "down": (0, 1), "left": (-1, 0), "right": (1, 0)][rest[0]],
                  let pixels = rest.count == 2 ? Int(rest[1]) : 500 else {
                throw ParseError(description: "browser scroll needs up, down, left or right and optional pixels")
            }
            request.args["dx"] = String(direction.0 * pixels)
            request.args["dy"] = String(direction.1 * pixels)
        case "click":
            try need(1, "a ref or CSS selector")
            request.args["target"] = rest[0]
        case "fill":
            try need(2, "a ref or CSS selector, and the text")
            (request.args["target"], request.args["text"]) = (rest[0], rest[1])
        case "eval":
            try need(1, "the JavaScript, quoted")
            request.args["code"] = rest[0]
        case "screenshot":
            guard rest.count <= 1 else { throw ParseError(description: "browser screenshot takes one file at most") }
            if let path = rest.first {
                request.args["path"] = URL(filePath: path, relativeTo: URL(filePath: FileManager.default.currentDirectoryPath)).path
            }
        default:
            throw ParseError(description: "unknown browser action \(action)")
        }
    }

    // An existing file the pane can show, so `data.json` isn't read as a host name.
    static func fileURL(_ text: String, cwd: String = FileManager.default.currentDirectoryPath) -> URL? {
        guard !text.contains("://"), OpenShim.shows(text) else { return nil }
        let url = URL(filePath: text, relativeTo: URL(filePath: cwd, directoryHint: .isDirectory)).standardizedFileURL
        return FileManager.default.fileExists(atPath: url.path) ? url.absoluteURL : nil
    }

    // `example.com` gets https, `localhost:3000` gets http; anything with a scheme is kept.
    static func browserURL(_ text: String) -> URL? {
        if text.contains("://") { return URL(string: text) }
        let local = text.hasPrefix("localhost") || text.hasPrefix("127.0.0.1")
        return URL(string: (local ? "http://" : "https://") + text)
    }

    static func usageFailure() -> Int32 { fail(usage) }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data("saltty: \(message)\n".utf8))
        return 1
    }

    static func send(_ request: Request, to path: String) -> Response? {
        guard var address = ControlSocket.address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0, var line = try? JSONEncoder().encode(request) else { return nil }
        line.append(10)
        let sent = line.withUnsafeBytes { write(fd, $0.baseAddress, line.count) }
        guard sent == line.count else { return nil }
        var reply = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while !reply.contains(10) {
            let count = read(fd, &chunk, chunk.count)
            if count <= 0 { break }
            reply.append(contentsOf: chunk[0..<count])
        }
        return try? JSONDecoder().decode(Response.self, from: reply)
    }
}
