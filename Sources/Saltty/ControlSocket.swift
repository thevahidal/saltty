import Foundation

struct Request: Codable, Equatable {
    var cmd: String
    var pane: Int?
    var args: [String: String] = [:]
}

extension Request {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cmd = try container.decode(String.self, forKey: .cmd)
        pane = try container.decodeIfPresent(Int.self, forKey: .pane)
        args = try container.decodeIfPresent([String: String].self, forKey: .args) ?? [:]
    }
}

struct Response: Codable, Equatable {
    var ok: Bool
    var error: String?
    var pane: Int?
    var panes: [Int]?
    var tab: Int?

    static let success = Response(ok: true)
    static func failure(_ message: String) -> Response { Response(ok: false, error: message) }
}

// One JSON request per line, one JSON reply per line. Same-user only: the directory is 0700.
final class ControlSocket {
    static let path = NSTemporaryDirectory() + "saltty-\(getpid())/sock"
    // Links to the Saltty binary: `tmux` (on PATH inside the `claude()` wrapper) and `saltty-browser` ($BROWSER).
    static let bin = (path as NSString).deletingLastPathComponent + "/bin"
    private var listener: Int32 = -1

    func start(handler: @escaping @Sendable (Request) -> Response) {
        let directory = (Self.path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        unlink(Self.path)
        try? FileManager.default.createDirectory(atPath: Self.bin, withIntermediateDirectories: true)
        for name in ["tmux", "saltty-browser"] {
            if let binary = Bundle.main.executablePath {
                try? FileManager.default.createSymbolicLink(atPath: Self.bin + "/" + name, withDestinationPath: binary)
            }
        }
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0, var address = Self.address(Self.path) else { return }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else { return }
        chmod(Self.path, 0o600)
        listen(listener, 8)
        let fd = listener
        Thread.detachNewThread {
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { return }
                Thread.detachNewThread { Self.serve(client, handler) }
            }
        }
    }

    func stop() {
        if listener >= 0 { close(listener) }
        unlink(Self.path)
        try? FileManager.default.removeItem(atPath: Self.bin)
        rmdir((Self.path as NSString).deletingLastPathComponent)
    }

    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
        return address
    }

    private static func serve(_ client: Int32, _ handler: @Sendable (Request) -> Response) {
        defer { close(client) }
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(client, &chunk, chunk.count)
            if count <= 0 { return }
            buffer.append(contentsOf: chunk[0..<count])
            while let newline = buffer.firstIndex(of: 10) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                let response: Response
                if let request = try? JSONDecoder().decode(Request.self, from: line) {
                    response = DispatchQueue.main.sync { handler(request) }
                } else {
                    response = .failure("bad request")
                }
                var out = (try? JSONEncoder().encode(response)) ?? Data()
                out.append(10)
                out.withUnsafeBytes { _ = write(client, $0.baseAddress, out.count) }
            }
        }
    }
}
