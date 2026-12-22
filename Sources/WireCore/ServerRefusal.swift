// What the user reads when a server is refused because of its identity.

public enum ServerRefusal {
    /// What to tell the user when a server is refused.
    public static func explanation(host: String, port: Int, shown: String, recorded: String,
                                   postQuantum: Bool, file: String) -> [String] {
        // As written in the file by KnownServerIdentities.
        let key = "\(host.lowercased()):\(port)"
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
