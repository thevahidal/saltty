import Foundation

// Runs as `tmux` inside the `claude()` wrapper: the calls Claude Code's agent teams make, mapped to saltty panes.
// Pane `%N` is saltty pane N; window `@N` is tab N.
enum Tmux {
    enum Output: Equatable { case pane, window, panes }
    enum Plan: Equatable {
        case done(String)
        case request(Request, Output?)
        case fail(String)
    }

    // Flags that take a value; every other letter is a switch, and switches can be joined (`-Av`).
    private static let valued = Set("tFlTxyscnS")

    static func parse(_ args: [String], environment: [String: String]) -> Plan {
        var args = args[...]
        // Global flags. `-S` is our socket path in $TMUX, so it's ignored.
        while let first = args.first, first.hasPrefix("-") {
            args = args.dropFirst()
            switch first {
            case "-V": return .done("tmux 3.5 (saltty)")
            case "-S": args = args.dropFirst()
            case "-L": return .fail("separate tmux servers aren't supported; use teammate mode inside saltty")
            default: return .fail("unknown option \(first)")
            }
        }
        guard let command = args.popFirst() else { return .fail("no command") }
        var flags: [Character: String] = [:]
        var rest: [String] = []
        while let arg = args.popFirst() {
            if arg == "--" { rest = Array(args); break }
            guard arg.hasPrefix("-"), arg.count > 1 else { rest = [arg] + args; break }
            var letters = arg.dropFirst()
            while let letter = letters.popFirst() {
                if valued.contains(letter) {
                    flags[letter] = letters.isEmpty ? args.popFirst() ?? "" : String(letters)
                    break
                }
                flags[letter] = ""
            }
        }

        let own = environment["SALTTY_PANE_ID"].flatMap { Int($0) }
        let target = flags["t"]
        let pane = target.flatMap { id("%", $0) } ?? own
        func request(_ cmd: String, _ args: [String: String] = [:], _ output: Output? = nil) -> Plan {
            .request(Request(cmd: cmd, pane: pane, args: args), output)
        }

        switch command {
        case "display-message":
            switch rest.first {
            case "#{pane_id}": return pane.map { .done("%\($0)") } ?? .fail("no pane")
            case "#{window_id}": return request("pane-info", [:], .window)
            default: return .fail("display-message only knows #{pane_id} and #{window_id}")
            }
        case "list-panes":
            let tab = target.flatMap { id("@", $0) }
            return request("list-panes", tab.map { ["tab": String($0)] } ?? [:], .panes)
        case "split-window":
            // Claude starts teammates with `cat`, then respawns the pane; a plain shell does the same job.
            var args = ["direction": "auto", "fallback": flags["v"] != nil ? "down" : "right"]
            if flags["d"] == nil { args["focus"] = "1" }
            return request("split", args, flags["P"] != nil ? .pane : nil)
        case "respawn-pane":
            // Like tmux: one argument is a shell command, several are argv.
            let text = rest.count == 1 ? rest[0] : rest.map(shellQuote).joined(separator: " ")
            guard let typed = typeable(text) else { return .fail("can't write the command to a file") }
            return request("send-keys", ["text": typed, "enter": "1"])
        case "select-pane":
            guard let title = flags["T"] else { return .done("") }
            return request("set-title", ["title": title])
        case "kill-pane":
            return request("close")
        case "set-option", "show-options", "select-layout", "resize-pane":
            return .done("")
        default:
            return .fail("saltty's tmux doesn't support \(command)")
        }
    }

    static func run(_ args: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> Int32 {
        // Only the `claude()` wrapper points $TMUX at saltty; everyone else gets the real tmux.
        guard let socket = environment["SALTTY_SOCKET"], environment["TMUX"]?.hasPrefix(socket + ",") == true else {
            return realTmux(args, path: environment["PATH"] ?? "")
        }
        switch parse(args, environment: environment) {
        case .done(let text):
            if !text.isEmpty { print(text) }
            return 0
        case .fail(let message):
            FileHandle.standardError.write(Data("saltty: \(message)\n".utf8))
            return 1
        case .request(let request, let output):
            guard let socket = environment["SALTTY_SOCKET"], let response = CLI.send(request, to: socket) else {
                FileHandle.standardError.write(Data("saltty: not running inside saltty\n".utf8))
                return 1
            }
            guard response.ok else {
                FileHandle.standardError.write(Data("saltty: \(response.error ?? "failed")\n".utf8))
                return 1
            }
            switch output {
            case .pane: response.pane.map { print("%\($0)") }
            case .window: response.tab.map { print("@\($0)") }
            case .panes: (response.panes ?? []).forEach { print("%\($0)") }
            case nil: break
            }
            return 0
        }
    }

    // The first `tmux` on PATH that isn't saltty.
    private static func realTmux(_ args: [String], path: String) -> Int32 {
        let me = Bundle.main.executablePath.map { URL(filePath: $0).resolvingSymlinksInPath().path }
        let candidates = path.split(separator: ":").map { $0 + "/tmux" } + ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux"]
        guard let real = candidates.first(where: {
            FileManager.default.isExecutableFile(atPath: $0) && URL(filePath: $0).resolvingSymlinksInPath().path != me
        }) else {
            FileHandle.standardError.write(Data("saltty: tmux not found\n".utf8))
            return 127
        }
        let argv = ([real] + args).map { strdup($0) } + [nil]
        execv(real, argv)
        return 127
    }

    // A shell that isn't reading yet keeps only 1024 bytes of a typed line, so longer commands go through a file.
    private static func typeable(_ command: String) -> String? {
        guard command.utf8.count >= 1000 else { return command }
        let file = FileManager.default.temporaryDirectory.appending(path: "saltty-respawn-\(UUID().uuidString)").path
        let script = "rm -f \(shellQuote(file))\n\(command)\n"
        guard FileManager.default.createFile(atPath: file, contents: Data(script.utf8), attributes: [.posixPermissions: 0o600]) else {
            return nil
        }
        return ". \(shellQuote(file))"
    }

    private static func id(_ prefix: String, _ target: String) -> Int? {
        target.hasPrefix(prefix) ? Int(target.dropFirst()) : nil
    }
}

func shellQuote(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}
