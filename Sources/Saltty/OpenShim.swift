import Foundation

// `open` in saltty shells: web pages go to the browser pane beside the caller, everything else to macOS `open`.
// Agents already run `open <url>`, so they use the pane without being told.
enum OpenShim {
    static let systemOpen = "/usr/bin/open"

    // Files the pane can show: what WebKit displays by itself, and what `Preview` renders.
    static let shown: Set<String> = [
        "html", "htm", "pdf", "png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "bmp", "tif", "tiff", "avif",
        "mp4", "mov", "m4v", "webm", "mp3", "m4a", "wav", "aiff", "flac", "ogg", "json", "txt", "log", "csv", "tsv", "md", "markdown",
    ]

    static func shows(_ path: String) -> Bool { shown.contains((path as NSString).pathExtension.lowercased()) }

    // The pages to show, or nil to hand the whole call to macOS `open`: any flag, or anything that isn't a page.
    static func pages(_ args: [String], cwd: String, exists: (String) -> Bool) -> [String]? {
        guard !args.isEmpty, !args.contains(where: { $0.hasPrefix("-") }) else { return nil }
        var pages: [String] = []
        for arg in args {
            let lower = arg.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") || (lower.hasPrefix("file://") && shows(arg)) {
                pages.append(arg)
            } else if shows(arg) {
                let path = URL(filePath: arg, relativeTo: URL(filePath: cwd, directoryHint: .isDirectory)).standardizedFileURL
                guard exists(path.path) else { return nil }
                pages.append(path.absoluteString)
            } else {
                return nil
            }
        }
        return pages
    }

    static func run(_ args: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> Int32 {
        guard environment["SALTTY_SOCKET"] != nil, Settings.load().openInPane,
              let pages = pages(args, cwd: FileManager.default.currentDirectoryPath, exists: { FileManager.default.fileExists(atPath: $0) })
        else { return system(args) }
        // Quiet, like macOS `open`. A page saltty can't show still opens, in the default browser.
        let pane = environment["SALTTY_PANE_ID"].flatMap { Int($0) }
        let failed = pages.filter { page in
            guard let socket = environment["SALTTY_SOCKET"],
                  let request = try? CLI.parse(["browser", "open", page], pane: pane),
                  let response = CLI.send(calling(request, pane: pane, several: pages.count > 1), to: socket) else { return true }
            return !response.ok
        }
        return failed.isEmpty ? 0 : system(failed)
    }

    // Several pages at once each need their own tab.
    private static func calling(_ request: Request, pane: Int?, several: Bool) -> Request {
        var request = request
        request.args["config"] = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]
        request.args["caller"] = pane.map(String.init)
        if several { request.args["new"] = "1" }
        return request
    }

    private static func system(_ args: [String]) -> Int32 {
        let argv = ([systemOpen] + args).map { strdup($0) } + [nil]
        execv(systemOpen, argv)
        return 1
    }
}
