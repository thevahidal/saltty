import Foundation

indirect enum LayoutSpec: Codable, Equatable {
    case pane(cwd: String?, command: String?)
    case browser(url: String)
    case split(axis: Axis, first: LayoutSpec, second: LayoutSpec)
}

struct TabSpec: Codable, Equatable {
    var name: String?
    var layout: LayoutSpec
}

struct SessionSpec: Codable, Equatable {
    var tabs: [TabSpec]
    var current: Int
}

extension SplitTree {
    // `make` gets each leaf: `.pane` or `.browser`.
    init(_ spec: LayoutSpec, make: (LayoutSpec) -> Pane) {
        switch spec {
        case .pane, .browser:
            self = .leaf(make(spec))
        case .split(let axis, let first, let second):
            self = .split(axis, 0.5, SplitTree(first, make: make), SplitTree(second, make: make))
        }
    }

    func spec(_ leaf: (Pane) -> LayoutSpec) -> LayoutSpec {
        switch self {
        case .leaf(let pane): leaf(pane)
        case .split(let axis, _, let a, let b): .split(axis: axis, first: a.spec(leaf), second: b.spec(leaf))
        }
    }
}

// ~/.config/saltty/session.json (last session) and tabs/<name>.json (pinned tabs).
enum TabStore {
    private static let root = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/saltty")
    private static var sessionFile: URL { root.appending(path: "session.json") }
    private static var pinnedDir: URL { root.appending(path: "tabs") }

    static func loadSession() -> SessionSpec? { read(sessionFile) }

    // nil deletes the file.
    static func saveSession(_ session: SessionSpec?) {
        if let session { write(session, to: sessionFile) } else { try? FileManager.default.removeItem(at: sessionFile) }
    }

    static func loadPinned() -> [(file: String, spec: TabSpec)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: pinnedDir, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in read(url).map { (url.deletingPathExtension().lastPathComponent, $0) } }
    }

    static func pin(_ spec: TabSpec, file: String) { write(spec, to: pinnedDir.appending(path: "\(file).json")) }

    static func unpin(file: String) { try? FileManager.default.removeItem(at: pinnedDir.appending(path: "\(file).json")) }

    private static func read<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            print("saltty: can't read \(url.path): \(error)")
            return nil
        }
    }

    private static func write<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(value).write(to: url, options: .atomic)
        } catch {
            print("saltty: can't write \(url.path): \(error)")
        }
    }
}
