import Foundation

indirect enum LayoutSpec: Codable, Equatable {
    case pane(cwd: String?, command: String?)
    // `tabs` and `current` only with more than one tab.
    case browser(url: String, tabs: [String]? = nil, current: Int? = nil, profile: String? = nil)
    case split(axis: Axis, first: LayoutSpec, second: LayoutSpec)
}

struct TabSpec: Codable, Equatable {
    var name: String?
    var layout: LayoutSpec
    // Names this tab's Rewind log across launches.
    var key: String?
}

struct WindowSpec: Codable, Equatable {
    var tabs: [TabSpec]
    var current: Int
    var frame: String?
}

struct SessionSpec: Codable, Equatable {
    var windows: [WindowSpec]
}

extension SessionSpec {
    // Sessions from before multiple windows are a single window's fields.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        windows = try container.decodeIfPresent([WindowSpec].self, forKey: .windows) ?? [WindowSpec(from: decoder)]
    }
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

// Pinned tabs stay left of the rest, so a tab only moves within its own group.
func clampedMove(of from: Int, to: Int, pinned: [Bool]) -> Int {
    let group = pinned.indices.filter { pinned[$0] == pinned[from] }
    return min(max(to, group.first!), group.last!)
}

// Where a tab from another window goes: as asked, but on its side of the pinned boundary.
func insertionIndex(_ index: Int, pinned: Bool, among: [Bool]) -> Int {
    let boundary = among.filter { $0 }.count
    return pinned ? min(index, boundary) : max(boundary, min(index, among.count))
}

// ~/.config/saltty/session.json (last session), tabs/<name>.json (pinned tabs) and pinned-order.json.
enum TabStore {
    // A saltty under development keeps its own.
    static let devHome = ProcessInfo.processInfo.environment["SALTTY_HOME"].map { URL(filePath: $0) }
    static let root = devHome ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/saltty")
    private static var sessionFile: URL { root.appending(path: "session.json") }
    private static var pinnedDir: URL { root.appending(path: "tabs") }
    private static var orderFile: URL { root.appending(path: "pinned-order.json") }

    static func loadSession() -> SessionSpec? { read(sessionFile) }

    // nil deletes the file.
    static func saveSession(_ session: SessionSpec?) {
        if let session { write(session, to: sessionFile) } else { try? FileManager.default.removeItem(at: sessionFile) }
    }

    static func loadPinned() -> [(file: String, spec: TabSpec)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: pinnedDir, includingPropertiesForKeys: nil)) ?? []
        let files = urls.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }
        return ordered(files, by: read(orderFile) ?? [])
            .compactMap { file in read(pinnedDir.appending(path: "\(file).json")).map { (file, $0) } }
    }

    // Files missing from the saved order go last, by name.
    static func ordered(_ files: [String], by order: [String]) -> [String] {
        files.sorted { (order.firstIndex(of: $0) ?? order.count, $0) < (order.firstIndex(of: $1) ?? order.count, $1) }
    }

    static func saveOrder(_ files: [String]) { write(files, to: orderFile) }

    static func pin(_ spec: TabSpec, file: String) { write(spec, to: pinnedDir.appending(path: "\(file).json")) }

    static func unpin(file: String) { try? FileManager.default.removeItem(at: pinnedDir.appending(path: "\(file).json")) }

    static func read<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            print("saltty: can't read \(url.path): \(error)")
            return nil
        }
    }

    static func write<T: Encodable>(_ value: T, to url: URL, pretty: Bool = true) {
        let encoder = JSONEncoder()
        if pretty { encoder.outputFormatting = [.prettyPrinted, .sortedKeys] }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(value).write(to: url, options: .atomic)
        } catch {
            print("saltty: can't write \(url.path): \(error)")
        }
    }
}
