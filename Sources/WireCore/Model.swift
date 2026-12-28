// The data the client holds about a server session, free of any network or terminal code.

import Foundation

public struct User: Equatable {
    public var id: UInt32
    public var nick: String
    public var status: String
    public var idle: Bool
    /// The account colour of the server (0 black, 1 red, 2 orange, 3 green, 4 blue, 5 purple).
    public var color: UInt32

    public init(id: UInt32, nick: String, status: String = "", idle: Bool = false, color: UInt32 = 0) {
        self.id = id
        self.nick = nick
        self.status = status
        self.idle = idle
        self.color = color
    }

    public var tint: Tint {
        switch color {
        case 1: return .red
        case 2: return .orange
        case 3: return .green
        case 4: return .blue
        case 5: return .purple
        default: return .plain
        }
    }
}

public struct ServerSummary: Equatable {
    public var name: String
    public var description: String
    public var version: String
    public var host: String
    public var startTime: Date?
    public var filesCount: UInt64
    public var filesSize: UInt64
    /// How the session keys were agreed, in words.
    public var keyExchange: String
    public var cipher: String

    public init(name: String = "", description: String = "", version: String = "", host: String = "",
                startTime: Date? = nil, filesCount: UInt64 = 0, filesSize: UInt64 = 0,
                keyExchange: String = "", cipher: String = "") {
        self.name = name
        self.description = description
        self.version = version
        self.host = host
        self.startTime = startTime
        self.filesCount = filesCount
        self.filesSize = filesSize
        self.keyExchange = keyExchange
        self.cipher = cipher
    }
}

public struct Board: Equatable {
    public var name: String
    public var readable: Bool
    public var writable: Bool

    public init(name: String, readable: Bool = true, writable: Bool = true) {
        self.name = name
        self.readable = readable
        self.writable = writable
    }
}

public struct ThreadSummary: Equatable {
    public var id: String
    public var board: String
    public var subject: String
    public var nick: String
    public var replies: UInt32
    public var date: Date?
    public var latestReplyDate: Date?

    public init(id: String, board: String, subject: String, nick: String, replies: UInt32 = 0,
                date: Date? = nil, latestReplyDate: Date? = nil) {
        self.id = id
        self.board = board
        self.subject = subject
        self.nick = nick
        self.replies = replies
        self.date = date
        self.latestReplyDate = latestReplyDate
    }
}

public struct Post: Equatable {
    /// The uuid of the post, when the server says it.
    public var id: String?
    public var nick: String
    public var date: Date?
    public var text: String
    /// The names of the files attached.
    public var files: [String]

    public init(id: String? = nil, nick: String, date: Date? = nil, text: String, files: [String] = []) {
        self.id = id
        self.files = files
        self.nick = nick
        self.date = date
        self.text = text
    }
}

/// The files attached to a message, which a terminal cannot show: a line for each, apart from the text
/// so that their names are not taken for what was said.
enum Attachment {
    static func joining(_ names: [String], to text: String) -> String {
        guard !names.isEmpty else { return text }
        return ([text] + names.map { "[attached file: \(TextWidth.sanitize($0))]" }).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

public struct FileEntry: Equatable {
    public enum Kind: Equatable {
        case file, directory, uploads, dropBox, sync

        public var isFolder: Bool { self != .file }

        public var label: String {
            switch self {
            case .file: return "file"
            case .directory: return "dir"
            case .uploads: return "uploads"
            case .dropBox: return "dropbox"
            case .sync: return "sync"
            }
        }
    }

    public var path: String
    public var kind: Kind
    public var size: UInt64
    public var itemCount: UInt32
    public var modified: Date?

    public init(path: String, kind: Kind, size: UInt64 = 0, itemCount: UInt32 = 0, modified: Date? = nil) {
        self.path = path
        self.kind = kind
        self.size = size
        self.itemCount = itemCount
        self.modified = modified
    }

    public var name: String { Format.lastComponent(path) }
}

/// A search the server did not give the whole answer of.
public enum SearchLimit: Equatable {
    /// It holds the most a server gives.
    case reached
    /// The same, from an older server that searched everywhere: the rest of the folder may be missing.
    case reachedElsewhere
}

/// The lines of a `wired.file.info` or `wired.user.info` answer, already as label and value.
public struct Details: Equatable {
    public var title: String
    public var rows: [(String, String)]

    public init(title: String, rows: [(String, String)]) {
        self.title = title
        self.rows = rows
    }

    public static func == (lhs: Details, rhs: Details) -> Bool {
        lhs.title == rhs.title && lhs.rows.count == rhs.rows.count
            && zip(lhs.rows, rhs.rows).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
    }
}

public struct TransferProgress: Equatable {
    public enum Direction: Equatable { case download, upload }
    public enum State: Equatable {
        case starting
        case queued(position: Int)
        case running
        case finished
        case failed(String)
        /// Stopped by the user.
        case cancelled
    }

    public var id: Int
    public var direction: Direction
    public var name: String
    public var done: UInt64
    public var total: UInt64
    /// Bytes per second.
    public var speed: Double
    public var state: State
    /// Where the transfer started, when it resumed a partial one.
    public var resumedFrom: UInt64
    /// Where the file was written (download) or sent (upload).
    public var destination: String

    public init(id: Int, direction: Direction, name: String, done: UInt64 = 0, total: UInt64 = 0, speed: Double = 0,
                state: State = .starting, resumedFrom: UInt64 = 0, destination: String = "") {
        self.id = id
        self.direction = direction
        self.name = name
        self.done = done
        self.total = total
        self.speed = speed
        self.state = state
        self.resumedFrom = resumedFrom
        self.destination = destination
    }

    public var isActive: Bool {
        switch state {
        case .starting, .queued, .running: return true
        case .finished, .failed, .cancelled: return false
        }
    }

    public var verb: String { direction == .download ? "get" : "put" }

    /// One line that says where the transfer is.
    public var summary: String {
        switch state {
        case .starting:
            return "\(verb) \(name): starting"
        case .queued(let position):
            return "\(verb) \(name): queued at position \(position)"
        case .running:
            let speedText = speed > 0 ? ", \(Format.bytes(UInt64(speed)))/s" : ""
            return "\(verb) \(name): \(Format.progressBar(done: done, total: total, width: 16)) "
                + "\(Format.bytes(done)) of \(Format.bytes(total))\(speedText)"
        case .finished:
            let resumed = resumedFrom > 0 ? ", resumed at \(Format.bytes(resumedFrom))" : ""
            return "\(verb) \(name): done, \(Format.bytes(total))\(resumed) -> \(destination)"
        case .failed(let reason):
            return "\(verb) \(name): failed: \(reason)"
        case .cancelled:
            guard done > 0 else { return "\(verb) \(name): cancelled before it began" }
            // What was sent is not all written on the other side: only the server knows where it stopped.
            let place = direction == .download ? " at \(Format.bytes(done)) of \(Format.bytes(total))" : ""
            return "\(verb) \(name): cancelled\(place); /\(verb) again resumes it"
        }
    }
}

/// What the network side tells the engine.
public enum ServerEvent: Equatable {
    case connecting(String)
    case connected(ServerSummary, userID: UInt32, nick: String)
    /// A note about the server's identity (recorded, known, absent).
    case notice(String)
    case connectionLost(String)
    /// An attempt to connect failed; another will follow.
    case connectFailed(String)
    case reconnecting(seconds: Double, attempt: Int)
    /// The connection will not be tried again (identity refused, login refused).
    case connectionRefused([String])
    case serverInfo(ServerSummary)

    case chatList(id: UInt32, name: String)
    case chatListDone
    case chatCreated(id: UInt32, name: String)
    case chatDeleted(id: UInt32)
    case userList(chat: UInt32, User)
    case userListDone(chat: UInt32)
    case userJoin(chat: UInt32, User)
    case userLeave(chat: UInt32, id: UInt32)
    case userStatus(chat: UInt32, User)
    case userRemoved(chat: UInt32, id: UInt32, by: UInt32?, reason: String, how: String)
    case topic(chat: UInt32, nick: String, text: String)
    case say(chat: UInt32, userID: UInt32, text: String, files: [String] = [])
    case action(chat: UInt32, userID: UInt32, text: String, files: [String] = [])
    case privateMessage(userID: UInt32, text: String, files: [String] = [])
    case broadcast(userID: UInt32, text: String)

    case boardList(Board)
    case boardListDone
    case threadList(ThreadSummary)
    case threadListDone
    case thread(id: String, text: String, files: [String] = [])
    case post(thread: String, Post)
    case postListDone(thread: String)
    case threadAdded(ThreadSummary, text: String = "", isOwn: Bool = false)
    /// `nick`, `text` and `isOwn` are those of a new reply, when there is one.
    case threadChanged(thread: String, board: String, subject: String, replies: UInt32, nick: String?, text: String = "", isOwn: Bool = false)

    case fileList(FileEntry)
    case fileListDone(path: String, available: UInt64)
    /// Something found by the search of that number.
    case fileFound(search: Int, FileEntry)
    case searchDone(search: Int, limit: SearchLimit?)
    case fileInfo(Details)
    case userInfo(Details)

    case error(name: String, text: String)
    case transfer(TransferProgress)
    /// What the server says of the shared thing of that number.
    case sharedResolved(Int, SharedDetail)
}

/// What the engine asks the network side, or the application, to do.
public enum Request: Equatable {
    case joinChat(UInt32)
    case leaveChat(UInt32)
    case say(chat: UInt32, text: String)
    case action(chat: UInt32, text: String)
    case setTopic(chat: UInt32, text: String)
    case setNick(String)
    case setStatus(String)
    case privateMessage(userID: UInt32, text: String)
    case broadcast(String)
    case getChats
    case getBoards
    case subscribeBoards
    case getThreads(board: String)
    case getThread(id: String)
    case addThread(board: String, subject: String, text: String)
    case addPost(thread: String, subject: String, text: String)
    case listDirectory(String)
    /// `folder` is nil for the whole server.
    case search(Int, query: String, folder: String?)
    case getFileInfo(String)
    case getUserInfo(UInt32)
    /// Asks the server about a shared thing, for its number; answered by `sharedResolved`.
    case resolveShared(Int, SharedLink.Target)
    case download(remote: String, local: String?, size: UInt64?)
    case upload(local: String, remoteDirectory: String)
    case cancelTransfer(Int)
    case saveBookmark(String)
    case listBookmarks
    case reconnect
    case quit
    case sleep(Double)
    case waitTransfers
}
