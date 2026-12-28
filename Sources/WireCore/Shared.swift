// What is shared in a chat or a private message: a thread, a post, a file or a folder, said as a
// title and a link. The rule of links belongs to the library (WiredLink), as the rule of nicknames
// does; the engine is given it.

import Foundation

/// A link to something on the server the message was said on.
public struct SharedLink: Equatable {
    public enum Target: Equatable {
        /// `board` is the board's path without a leading slash; uuids are in capitals.
        case thread(board: String?, thread: String, post: String?)
        case file(path: String)
    }

    public var target: Target
    /// The link as it is said: without a server when it is on the one it was said on.
    public var string: String

    public init(_ target: Target, string: String) {
        self.target = target
        self.string = string
    }

    /// The word that says what it is, as far as the link tells: a link to a path does not say whether
    /// it is a file or a folder.
    var kindWord: String {
        switch target {
        case .thread(_, _, let post): return post == nil ? "thread" : "post"
        case .file: return "file"
        }
    }
}

/// A part of a message: words, or something shared.
public enum SharedPiece: Equatable {
    case text(String)
    case shared(title: String?, link: SharedLink)
}

/// The shared rule of links, as the engine takes it.
public struct LinkRule {
    /// A message cut into its words and what it shares. A link to another server is words.
    public var pieces: (_ message: String) -> [SharedPiece]
    /// A link typed by the user, with the server it names, if it names one.
    public var parse: (_ text: String) -> (link: SharedLink, server: String?)?
    /// The link to a target, with a server ("host" or "host:port") or without.
    public var make: (_ target: SharedLink.Target, _ server: String?) -> SharedLink
    /// The line said in a chat: the title, a dash and the link.
    public var line: (_ title: String?, _ link: SharedLink) -> String

    public init(pieces: @escaping (_ message: String) -> [SharedPiece],
                parse: @escaping (_ text: String) -> (link: SharedLink, server: String?)?,
                make: @escaping (_ target: SharedLink.Target, _ server: String?) -> SharedLink,
                line: @escaping (_ title: String?, _ link: SharedLink) -> String) {
        self.pieces = pieces
        self.parse = parse
        self.make = make
        self.line = line
    }

    /// Without the library: nothing is shared, every message is words.
    public static let none = LinkRule(pieces: { [.text($0)] }, parse: { _ in nil },
                                      make: { target, _ in SharedLink(target, string: "") },
                                      line: { title, link in [title ?? "", link.string].filter { !$0.isEmpty }.joined(separator: " — ") })
}

/// What the server says of something shared, with the rights of the user.
public enum SharedDetail: Equatable {
    case thread(subject: String, nick: String, date: Date?, replies: UInt32)
    /// A post of a thread: the subject is the thread's, the nick and the date the post's.
    case post(subject: String, nick: String, date: Date?)
    case file(size: UInt64)
    case folder(items: UInt32)
    /// It was removed, or never was.
    case gone
    /// The user may not read that board, or see that file.
    case notAllowed
}

/// Something shared in the session, by its number: the same link keeps the same number.
struct SharedItem {
    let number: Int
    let link: SharedLink
    /// As it was said, newlines and all removed.
    var title: String?
    var detail: SharedDetail?

    /// The board of a thread or a post, when the link names it.
    var board: String? {
        if case .thread(let board, _, _) = link.target { return board }
        return nil
    }

    var path: String? {
        if case .file(let path) = link.target { return path }
        return nil
    }

    var kindWord: String {
        switch detail {
        case .folder: return "folder"
        case .file: return "file"
        default: return link.kindWord
        }
    }

    /// The title to show: the one said, else what the server says, else the name of the file.
    var shownTitle: String {
        if let title, !title.isEmpty { return title }
        switch detail {
        case .thread(let subject, _, _, _), .post(let subject, _, _):
            if !subject.isEmpty { return subject }
        default:
            break
        }
        if let path { return Format.lastComponent(path) }
        return "Thread"
    }

    /// The title to say again: what is known best.
    var titleToSay: String? {
        switch detail {
        case .thread(let subject, _, _, _), .post(let subject, _, _):
            if !subject.isEmpty { return subject }
        default:
            break
        }
        if let title, !title.isEmpty { return title }
        if let path { return Format.lastComponent(path) }
        return nil
    }
}

/// The mark of a line that shows something shared: its title (row 0) or its details (row 1).
public struct SharedMark: Equatable {
    public var number: Int
    public var row: Int
    /// The line as it was said, for batch mode.
    public var said: String
    /// The kind as the link says it (`thread`, `post`, `file`) and the link, for batch mode.
    public var kind: String
    public var link: String
    /// The kind as known now, shown on screen.
    public var shownKind: String

    public init(number: Int, row: Int, said: String, kind: String, link: String, shownKind: String) {
        self.number = number
        self.row = row
        self.said = said
        self.kind = kind
        self.link = link
        self.shownKind = shownKind
    }
}
