import Foundation

// `Saltty <command>` talks to the running app through the socket and exits; it never starts the UI.
enum CLI {
    static let commands = ["ping", "set-status", "notify", "split", "send-keys", "browser"]

    static let usage = """
        usage: Saltty <command>
          set-status <running|waiting|done|clear> [--pane N]
          notify <title> [body]
          split <left|right|up|down> [--pane N] [--cwd DIR] [--focus] [-- command...]
          send-keys [--pane N] [--enter] <text>
          browser open <url> [--pane N]   open in this tab's browser pane, or a new one
          setup claude    add Claude Code hooks that report agent state, and a zsh wrapper
                          so agent teammates open as panes (asks before each)
        """

    // Returns an exit code, or nil when the arguments aren't a CLI command and the app should start.
    static func run(_ args: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> Int32? {
        if args.first == "setup" { return setup(Array(args.dropFirst())) }
        guard let first = args.first, commands.contains(first) else { return nil }
        guard let socket = environment["SALTTY_SOCKET"] else { return fail("not running inside saltty") }
        let pane = environment["SALTTY_PANE_ID"].flatMap { Int($0) }
        let request: Request
        do { request = try parse(args, pane: pane) } catch { return fail("\(error)\n\(usage)") }
        guard let response = send(request, to: socket) else { return fail("cannot reach saltty at \(socket)") }
        guard response.ok else { return fail(response.error ?? "failed") }
        if request.cmd == "split", let id = response.pane { print(id) }
        return 0
    }

    private static func setup(_ args: [String]) -> Int32 {
        guard args == ["claude"] else { return fail("usage: Saltty setup claude") }
        let path = NSHomeDirectory() + "/.claude/settings.json"
        let binary = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let ask = { readLine()?.lowercased().hasPrefix("y") == true }
        let hooks = ClaudeSetup.run(settingsPath: path, binary: binary, confirm: ask)
        print()
        let wrapper = ShellSetup.run(rcPath: NSHomeDirectory() + "/.zshrc", confirm: ask)
        return max(hooks, wrapper)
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
            case "--focus": request.args["focus"] = "1"
            case "--enter": request.args["enter"] = "1"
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
        case "send-keys":
            guard positional.count == 1 else { throw ParseError(description: "send-keys needs the text") }
            request.args["text"] = positional[0]
        case "browser":
            guard positional.count == 2, positional[0] == "open", let url = browserURL(positional[1]) else {
                throw ParseError(description: "browser open needs a URL")
            }
            request.args["url"] = url.absoluteString
        default:
            break
        }
        return request
    }

    // `example.com` gets https, `localhost:3000` gets http; anything with a scheme is kept.
    static func browserURL(_ text: String) -> URL? {
        if text.contains("://") { return URL(string: text) }
        let local = text.hasPrefix("localhost") || text.hasPrefix("127.0.0.1")
        return URL(string: (local ? "http://" : "https://") + text)
    }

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
