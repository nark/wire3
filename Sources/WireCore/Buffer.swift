// A view of the client: a chat room, a private conversation, the boards, the files, the server.

import Foundation

/// One line of a view.
public struct Line: Equatable {
    public enum Kind: Equatable {
        /// Something somebody said.
        case say
        /// Something somebody did (`/me`).
        case action
        /// Something the client or the server tells the user.
        case info
        case error
        /// Content of a page (a list, a post): shown as it is, without time.
        case text
        /// A title inside a page.
        case heading
    }

    public var kind: Kind
    public var time: Date?
    public var nick: String?
    public var tint: Tint
    /// True for what the user wrote themselves.
    public var own: Bool
    public var text: String
    /// Columns by which the following rows are indented when the text is folded.
    public var hang = 0
    /// It names the user, or leads to what does: shown with `@` in front.
    public var names = false
    /// The number of the mention this line is, seen once the line is on screen.
    public var mention: Int?

    public init(_ kind: Kind, _ text: String, nick: String? = nil, time: Date? = nil, tint: Tint = .plain, own: Bool = false,
                hang: Int = 0, names: Bool = false) {
        self.names = names
        self.hang = hang
        self.kind = kind
        self.text = text
        self.nick = nick
        self.time = time
        self.tint = tint
        self.own = own
    }

    /// The line without time nor style, as batch mode prints it.
    public var plain: String {
        switch kind {
        case .say: return "<\(nick ?? "?")> \(text)"
        case .action: return "* \(nick ?? "?") \(text)"
        case .info: return "-- \(text)"
        case .error: return "!! \(text)"
        case .text: return text
        case .heading: return "== \(text)"
        }
    }

    /// The line as styled pieces: what comes before the text (time, nick), and the text.
    public func spans(timeText: String?) -> (prefix: [Span], body: Span) {
        var prefix: [Span] = []
        if let timeText, kind != .text, kind != .heading {
            prefix.append(Span(timeText + " ", .dim))
        }
        // A sign, not a colour alone. Bold carries it to the whole text of a message.
        if names { prefix.append(Span("@ ", Style(tint: .orange, bold: true))) }
        let said = names ? Style.bold : .plain
        switch kind {
        case .say:
            prefix.append(Span("<", .dim))
            prefix.append(Span(nick ?? "?", Style(tint: own ? .cyan : tint, bold: true)))
            prefix.append(Span("> ", .dim))
            return (prefix, Span(text, said))
        case .action:
            prefix.append(Span("* ", Style(tint: .orange)))
            prefix.append(Span((nick ?? "?") + " ", Style(tint: own ? .cyan : tint, bold: true)))
            return (prefix, Span(text, said))
        case .info:
            prefix.append(Span("-- ", Style(tint: .grey)))
            return (prefix, Span(text, Style(tint: .grey)))
        case .error:
            prefix.append(Span("!! ", Style(tint: .red, bold: true)))
            return (prefix, Span(text, Style(tint: .red)))
        case .text:
            // In a list, the sign takes the place of the margin: the columns stay in line.
            return (prefix, Span(names && text.hasPrefix("  ") ? String(text.dropFirst(2)) : text, said))
        case .heading:
            prefix.append(Span("== ", Style(tint: .blue, bold: true)))
            return (prefix, Span(text, Style(tint: .blue, bold: true)))
        }
    }
}

public final class Buffer {
    public enum Kind: Equatable {
        case server
        case chat(UInt32)
        /// A private conversation, known by the nick of the other person.
        case conversation(String)
        case boards
        case files
    }

    public var kind: Kind
    public var title: String
    public private(set) var lines: [Line] = []
    /// Messages received while the view was not shown.
    public var unread = 0
    /// Rows scrolled away: from the last row when `fromTop` is false, from the first otherwise.
    public var scroll = 0
    /// Pages (a list, a thread) are read from their first line; conversations from their last.
    public var fromTop = false
    /// The mention to bring on screen at the next drawing.
    public var reveal: Int?
    public static let lineLimit = 5000

    public init(kind: Kind, title: String) {
        self.kind = kind
        self.title = title
    }

    /// The name batch mode prints in front of each line of this view.
    public var label: String {
        switch kind {
        case .server: return "server"
        case .chat: return "#" + title
        case .conversation(let nick): return "@" + nick
        case .boards: return "boards"
        case .files: return "files"
        }
    }

    /// The short name shown in the status line.
    public var tabName: String {
        switch kind {
        case .server: return "server"
        case .chat: return "#" + title
        case .conversation(let nick): return "@" + nick
        case .boards: return "boards"
        case .files: return "files"
        }
    }

    func append(_ line: Line) {
        lines.append(line)
        if lines.count > Buffer.lineLimit { lines.removeFirst(lines.count - Buffer.lineLimit) }
        // A reader who scrolled back in a conversation stays where they are.
        if !fromTop, scroll > 0 { scroll += 1 }
    }

    func removeAllLines() {
        lines.removeAll()
        scroll = 0
    }
}
