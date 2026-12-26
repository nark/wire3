// The files wire keeps: its configuration (bookmarks, defaults) and where they live.

import Foundation
#if os(Windows)
import WiredSwift
#endif

/// A server the user gave a name to.
public struct Bookmark: Codable, Equatable {
    public var name: String
    public var host: String
    public var port: Int
    public var login: String
    public var nick: String?
    /// Never written by wire. A user who accepts the risk may add it to the file by hand.
    public var password: String?

    public init(name: String, host: String, port: Int = Target.defaultPort, login: String = "guest",
                nick: String? = nil, password: String? = nil) {
        self.name = name
        self.host = host
        self.port = port
        self.login = login
        self.nick = nick
        self.password = password
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        host = try container.decode(String.self, forKey: .host)
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? Target.defaultPort
        login = try container.decodeIfPresent(String.self, forKey: .login) ?? "guest"
        nick = try container.decodeIfPresent(String.self, forKey: .nick)
        password = try container.decodeIfPresent(String.self, forKey: .password)
    }
}

/// The content of `config.json`.
public struct WireConfig: Codable, Equatable {
    /// Nickname used when neither `--nick` nor the bookmark gives one.
    public var nick: String?
    public var status: String?
    /// Where downloads are written; the current directory when absent.
    public var downloads: String?
    /// Rings the bell of the terminal when a message names the user.
    public var bell: Bool?
    public var bookmarks: [Bookmark]

    public init(nick: String? = nil, status: String? = nil, downloads: String? = nil, bell: Bool? = nil, bookmarks: [Bookmark] = []) {
        self.bell = bell
        self.nick = nick
        self.status = status
        self.downloads = downloads
        self.bookmarks = bookmarks
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        nick = try container.decodeIfPresent(String.self, forKey: .nick)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        downloads = try container.decodeIfPresent(String.self, forKey: .downloads)
        bell = try container.decodeIfPresent(Bool.self, forKey: .bell)
        bookmarks = try container.decodeIfPresent([Bookmark].self, forKey: .bookmarks) ?? []
    }

    public func bookmark(named name: String) -> Bookmark? {
        bookmarks.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Adds a bookmark, or replaces the one of the same name. A password already written by
    /// the user in the replaced bookmark is kept when the server and the login are the same.
    public mutating func setBookmark(_ bookmark: Bookmark) {
        var bookmark = bookmark
        if let index = bookmarks.firstIndex(where: { $0.name.caseInsensitiveCompare(bookmark.name) == .orderedSame }) {
            let old = bookmarks[index]
            if bookmark.password == nil, old.host == bookmark.host, old.port == bookmark.port, old.login == bookmark.login {
                bookmark.password = old.password
            }
            bookmarks[index] = bookmark
        } else {
            bookmarks.append(bookmark)
        }
    }
}

/// Where wire keeps its files.
public struct ConfigPaths: Equatable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `$XDG_CONFIG_HOME/wire` when the variable holds an absolute path, else `~/.config/wire`,
    /// on every platform (macOS included).
    public init(environment: [String: String], home: String) {
        if let xdg = environment["XDG_CONFIG_HOME"], ConfigPaths.isAbsolute(xdg) {
            directory = URL(fileURLWithPath: xdg, isDirectory: true).appendingPathComponent("wire", isDirectory: true)
        } else {
            directory = URL(fileURLWithPath: home, isDirectory: true)
                .appendingPathComponent(".config", isDirectory: true)
                .appendingPathComponent("wire", isDirectory: true)
        }
    }

    /// On Windows a path starts with a drive or a server: "/folder" would depend on the current drive.
    static func isAbsolute(_ path: String) -> Bool {
        #if os(Windows)
        let start = Array(path.unicodeScalars.prefix(3))
        guard start.count == 3 else { return false }
        if start[0] == "\\", start[1] == "\\" { return true }
        return start[0].isASCII && start[0].properties.isAlphabetic && start[1] == ":" && (start[2] == "\\" || start[2] == "/")
        #else
        return path.hasPrefix("/")
        #endif
    }

    public var configFile: URL { directory.appendingPathComponent("config.json") }
    public var knownServersFile: URL { directory.appendingPathComponent("known_servers.json") }
}

public enum ConfigError: Error, CustomStringConvertible {
    case unreadable(path: String, reason: String)

    public var description: String {
        switch self {
        case .unreadable(let path, let reason): return "cannot read \(path): \(reason)"
        }
    }
}

public enum ConfigStore {
    /// Reads the configuration; a missing file is an empty configuration, a file that cannot
    /// be understood is an error (it is never overwritten silently).
    public static func load(from url: URL) throws -> WireConfig {
        guard FileManager.default.fileExists(atPath: url.path) else { return WireConfig() }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(WireConfig.self, from: data)
        } catch {
            throw ConfigError.unreadable(path: url.path, reason: describe(error))
        }
    }

    /// Writes the configuration, readable by its owner only.
    public static func save(_ config: WireConfig, to url: URL) throws {
        try PrivateFile.write(encode(config), to: url)
    }

    static func encode(_ config: WireConfig) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(config)
        data.append(0x0A)
        return data
    }

    private static func describe(_ error: Error) -> String {
        if let decoding = error as? DecodingError {
            switch decoding {
            case .dataCorrupted(let context): return "not valid JSON (\(context.debugDescription))"
            case .keyNotFound(let key, _): return "missing \"\(key.stringValue)\""
            case .typeMismatch(_, let context), .valueNotFound(_, let context):
                return "unexpected value at \(context.codingPath.map { $0.stringValue }.joined(separator: "."))"
            @unknown default: return "\(decoding)"
            }
        }
        return error.localizedDescription
    }
}

/// Files that only their owner may read.
public enum PrivateFile {
    public static func write(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        #if os(Windows)
        // Modes protect nothing there: the library writes an access list for the user alone.
        if !FileManager.default.fileExists(atPath: directory.path) {
            try WiredSwift.PrivateFile.createDirectory(atPath: directory.path)
        }
        try WiredSwift.PrivateFile.replace(data, atPath: url.path)
        #else
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
    }
}
