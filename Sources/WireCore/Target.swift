// The server named on the command line.

/// Where to connect and as whom.
public struct Target: Equatable {
    public var host: String
    public var port: Int
    public var login: String?
    /// nil when no password was written; an empty string when an empty one was (`user:@host`).
    public var password: String?

    public static let defaultPort = 4871

    public init(host: String, port: Int = Target.defaultPort, login: String? = nil, password: String? = nil) {
        self.host = host
        self.port = port
        self.login = login
        self.password = password
    }

    public enum ParseError: Error, Equatable, CustomStringConvertible {
        case empty
        case noHost
        case badPort(String)
        case badScheme(String)

        public var description: String {
            switch self {
            case .empty: return "no server given"
            case .noHost: return "the address has no host name"
            case .badPort(let port): return "\"\(port)\" is not a port number (1 to 65535)"
            case .badScheme(let scheme): return "\"\(scheme)://\" addresses are not handled, only wired://"
            }
        }
    }

    /// Reads `[wired://][user[:password]@]host[:port]`. The host may be an IPv6 address
    /// between brackets. Login and password may be percent-encoded; a password may hold `@`
    /// and `:` as they are (the last `@` separates the host).
    public static func parse(_ text: String) throws -> Target {
        var rest = Substring(CommandParser.trim(text))
        guard !rest.isEmpty else { throw ParseError.empty }

        if let range = rest.range(of: "://") {
            let scheme = rest[..<range.lowerBound].lowercased()
            guard scheme == "wired" else { throw ParseError.badScheme(scheme) }
            rest = rest[range.upperBound...]
        }
        // A path after the host is not used.
        var login: String?
        var password: String?
        if let at = rest.lastIndex(of: "@") {
            let credentials = rest[..<at]
            rest = rest[rest.index(after: at)...]
            if let colon = credentials.firstIndex(of: ":") {
                login = decode(String(credentials[..<colon]))
                password = decode(String(credentials[credentials.index(after: colon)...]))
            } else {
                login = decode(String(credentials))
            }
            if login?.isEmpty == true { login = nil }
        }
        if let slash = rest.firstIndex(of: "/") { rest = rest[..<slash] }

        var host: String
        var portText: String?
        if rest.hasPrefix("[") {
            guard let close = rest.firstIndex(of: "]") else { throw ParseError.noHost }
            host = String(rest[rest.index(after: rest.startIndex)..<close])
            let after = rest[rest.index(after: close)...]
            if after.hasPrefix(":") { portText = String(after.dropFirst()) }
        } else if let colon = rest.lastIndex(of: ":"), rest.firstIndex(of: ":") == colon {
            host = String(rest[..<colon])
            portText = String(rest[rest.index(after: colon)...])
        } else {
            host = String(rest)
        }
        host = CommandParser.trim(host)
        guard !host.isEmpty, !host.contains(" ") else { throw ParseError.noHost }

        var port = Target.defaultPort
        if let portText {
            guard let value = Int(portText), value >= 1, value <= 65535 else { throw ParseError.badPort(portText) }
            port = value
        }
        return Target(host: host, port: port, login: login, password: password)
    }

    /// The address without the password, as shown to the user.
    public var display: String {
        let hostPart = host.contains(":") ? "[\(host)]" : host
        let address = port == Target.defaultPort ? hostPart : "\(hostPart):\(port)"
        return login.map { "\($0)@\(address)" } ?? address
    }

    private static func decode(_ text: String) -> String {
        guard text.contains("%") else { return text }
        var bytes: [UInt8] = []
        let utf8 = Array(text.utf8)
        var index = 0
        while index < utf8.count {
            if utf8[index] == 0x25, index + 2 < utf8.count,
               let value = UInt8(String(decoding: utf8[(index + 1)...(index + 2)], as: UTF8.self), radix: 16) {
                bytes.append(value)
                index += 3
            } else {
                bytes.append(utf8[index])
                index += 1
            }
        }
        return String(bytes: bytes, encoding: .utf8) ?? text
    }

    /// Percent-encodes a login or a password for a `wired://` address.
    public static func encode(_ text: String) -> String {
        var result = ""
        for byte in text.utf8 {
            let isPlain = (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E
            if isPlain {
                result.append(Character(UnicodeScalar(byte)))
            } else {
                let hex = String(byte, radix: 16, uppercase: true)
                result += "%" + (hex.count == 1 ? "0" + hex : hex)
            }
        }
        return result
    }
}
