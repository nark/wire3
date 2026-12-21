// The identities of the servers already met (trust on first use).

import Foundation

/// Remembers the identity each server showed at the first connection, and refuses a server
/// that later shows another one, or none: wire would otherwise hand the password to whoever
/// answers at the server's address.
///
/// The file is a JSON object: `"host:port"` gives the identity fingerprint, `"host:port#pq"`
/// the fingerprint of the post-quantum identity. After a legitimate change (server
/// reinstalled), the user removes the server's lines from the file.
public final class TrustStore {
    public enum Decision: Equatable {
        /// The identity is the one recorded.
        case known
        /// First contact: the identity has just been recorded.
        case recorded
        /// The server proves no identity and none was recorded: nothing can be compared.
        case withoutIdentity
        /// Another identity than the one recorded, or none any more.
        case refused(recorded: String)
    }

    public let fileURL: URL
    private let lock = NSLock()
    private var known: [String: String]
    /// Set when the file exists but cannot be understood: nothing is trusted and nothing is
    /// written over it.
    public private(set) var loadError: String?

    public init(fileURL: URL) {
        self.fileURL = fileURL
        self.known = [:]
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            known = try JSONDecoder().decode([String: String].self, from: data)
        } catch {
            loadError = "cannot read \(fileURL.path): it is not a JSON object of strings"
        }
    }

    public static func key(host: String, port: Int) -> String {
        "\(host.lowercased()):\(port)"
    }

    /// Decides for the identity a server showed while connecting (empty when it showed none).
    public func decide(fingerprint: String, host: String, port: Int) -> Decision {
        decide(shown: fingerprint, key: TrustStore.key(host: host, port: port))
    }

    /// Decides for the post-quantum identity, nil when the session had none. A server that
    /// never showed one may keep coming without (older server); once one has been seen it is
    /// expected every time, otherwise whoever answers could simply leave it out.
    public func decidePostQuantum(fingerprint: String?, host: String, port: Int) -> Decision {
        decide(shown: fingerprint ?? "", key: TrustStore.key(host: host, port: port) + "#pq")
    }

    private func decide(shown: String, key: String) -> Decision {
        lock.lock()
        defer { lock.unlock() }
        guard let stored = known[key] else {
            guard !shown.isEmpty else { return .withoutIdentity }
            known[key] = shown
            save()
            return .recorded
        }
        return stored == shown ? .known : .refused(recorded: stored)
    }

    public func fingerprint(host: String, port: Int) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return known[TrustStore.key(host: host, port: port)]
    }

    private func save() {
        guard loadError == nil else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard var data = try? encoder.encode(known) else { return }
        data.append(0x0A)
        try? PrivateFile.write(data, to: fileURL)
    }

    /// What to tell the user when a server is refused.
    public static func refusalExplanation(host: String, port: Int, shown: String, recorded: String,
                                          postQuantum: Bool, file: String) -> [String] {
        let key = TrustStore.key(host: host, port: port)
        let kind = postQuantum ? "post-quantum identity" : "identity"
        return [
            "The \(kind) of \(host):\(port) is not the one recorded at the first connection.",
            "  recorded: \(recorded)",
            "  shown:    \(shown.isEmpty ? "(none)" : shown)",
            "Not connecting: somebody may be answering in place of the server, and would receive your password.",
            "If the server was reinstalled and the change is expected, remove the lines \"\(key)\" and \"\(key)#pq\" from \(file) and connect again."
        ]
    }
}
