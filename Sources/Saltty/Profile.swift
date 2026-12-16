import CryptoKit
import WebKit

enum Profile {
    // A store of its own per name, kept on disk; nil is WebKit's shared default.
    static func store(_ name: String?) -> WKWebsiteDataStore {
        guard let name else { return .default() }
        let bytes = Array(SHA256.hash(data: Data("saltty-profile-\(name)".utf8)).prefix(16))
        return WKWebsiteDataStore(forIdentifier: UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15])))
    }
}
