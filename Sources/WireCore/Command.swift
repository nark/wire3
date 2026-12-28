// What the user can type: commands starting with "/" and plain text.

/// A command once understood.
public enum Command: Equatable {
    case help(String?)
    case quit
    case rooms
    case join(String?)
    case leave(String?)
    case message(nick: String, text: String)
    case query(String)
    case action(String)
    case nick(String)
    case status(String)
    case topic(String?)
    case who
    case whois(String)
    case broadcast(String)
    case boards
    case threads(String?)
    case read(String)
    case reply(String)
    case post(board: String, subject: String, text: String)
    case postFile(board: String, subject: String, path: String)
    case files(String?)
    case changeDirectory(String)
    case fileInfo(String)
    case search(folder: String?, query: String)
    case serverInfo
    case get(remote: String, local: String?)
    case put(local: String, remote: String?)
    case transfers
    case cancel(String?)
    /// Chat about a thread, a post, a file or a folder: say its title and its link in a chat or a
    /// private message. `place` is `#room` or `@nick`.
    case chatAbout(item: String?, place: String?, comment: String?)
    /// Print the link of something, with the server in it.
    case link(String?)
    /// Open something shared: by its number, or by a link; `download` gets a file.
    case open(String?, download: Bool)
    case window(String)
    case nextMention
    case nextWindow
    case previousWindow
    case close
    case clear
    case bookmarks
    case bookmark(String)
    case reconnect
    case sleep(Double)
    case wait
}

/// A line typed by the user.
public enum Input: Equatable {
    case empty
    /// Text for the current view.
    case text(String)
    case command(Command)
    /// A command that cannot be understood, with what to tell the user.
    case invalid(String)
}

public struct CommandHelp: Equatable {
    public let name: String
    public let aliases: [String]
    public let usage: String
    public let summary: String
}

public enum CommandParser {
    public static let help: [CommandHelp] = [
        CommandHelp(name: "help", aliases: ["h", "?"], usage: "/help [command]", summary: "List the commands, or explain one"),
        CommandHelp(name: "quit", aliases: ["q", "exit"], usage: "/quit", summary: "Disconnect and leave"),
        CommandHelp(name: "rooms", aliases: ["chats", "list"], usage: "/rooms", summary: "List the public chat rooms of the server"),
        CommandHelp(name: "join", aliases: ["j"], usage: "/join <room name or number>", summary: "Join a public chat room and show it"),
        CommandHelp(name: "leave", aliases: ["part"], usage: "/leave [room]", summary: "Leave a chat room (the current one by default)"),
        CommandHelp(name: "msg", aliases: ["m"], usage: "/msg <nick> <text>", summary: "Send a private message (quote a nick that has spaces)"),
        CommandHelp(name: "query", aliases: [], usage: "/query <nick>", summary: "Open the private conversation with somebody"),
        CommandHelp(name: "me", aliases: [], usage: "/me <text>", summary: "Say something in the third person"),
        CommandHelp(name: "nick", aliases: [], usage: "/nick <name>", summary: "Change your nickname"),
        CommandHelp(name: "status", aliases: [], usage: "/status [text]", summary: "Change your status line"),
        CommandHelp(name: "topic", aliases: [], usage: "/topic [text]", summary: "Show the topic of the room, or change it"),
        CommandHelp(name: "who", aliases: ["users"], usage: "/who", summary: "List who is in the current room"),
        CommandHelp(name: "whois", aliases: [], usage: "/whois <nick>", summary: "Ask the server about a user"),
        CommandHelp(name: "broadcast", aliases: [], usage: "/broadcast <text>", summary: "Send a message to everybody on the server"),
        CommandHelp(name: "boards", aliases: ["b"], usage: "/boards", summary: "Show the boards view and list the boards"),
        CommandHelp(name: "threads", aliases: [], usage: "/threads [board or number]", summary: "List the threads of a board"),
        CommandHelp(name: "read", aliases: ["r"], usage: "/read <number>", summary: "Read a thread of the list shown"),
        CommandHelp(name: "reply", aliases: [], usage: "/reply <text>", summary: "Post a reply in the thread being read"),
        CommandHelp(name: "post", aliases: [], usage: "/post <board or number> | <subject> | <text>", summary: "Start a new thread"),
        CommandHelp(name: "postfile", aliases: [], usage: "/postfile <board or number> | <subject> | <local path>",
                    summary: "Start a new thread with the content of a text file"),
        CommandHelp(name: "files", aliases: ["ls", "f"], usage: "/files [path or number]", summary: "Show the files view and list a folder"),
        CommandHelp(name: "cd", aliases: [], usage: "/cd <path, number or ..>", summary: "Go to a folder and list it"),
        CommandHelp(name: "search", aliases: ["find"], usage: "/search [folder] <words>",
                    summary: "Search files by name: everywhere, or under a folder (. for the one shown, /path or ./path)"),
        CommandHelp(name: "info", aliases: ["stat"], usage: "/info [path or number]", summary: "Server information, or details of a file"),
        CommandHelp(name: "get", aliases: ["download"], usage: "/get <path or number> [local path]", summary: "Download a file (resumes a partial download)"),
        CommandHelp(name: "put", aliases: ["upload"], usage: "/put <local path> [remote folder]",
                    summary: "Upload a file to the current folder (resumes when the server can)"),
        CommandHelp(name: "transfers", aliases: [], usage: "/transfers", summary: "List the transfers of this session"),
        CommandHelp(name: "cancel", aliases: [], usage: "/cancel [number, file name or all]",
                    summary: "Stop a transfer, running or waiting; what is done is kept, to be resumed"),
        CommandHelp(name: "chat", aliases: [], usage: "/chat [what] [| #room or @nick] [| comment]",
                    summary: "Chat about a thread, a post, a file or a folder: its title and link are said, nothing is copied"),
        CommandHelp(name: "link", aliases: [], usage: "/link [what]", summary: "Print the link of a thread, a post, a file or a folder"),
        CommandHelp(name: "open", aliases: [], usage: "/open [number or link] [get]",
                    summary: "Open what was shared: the thread in the boards, the file in the files; get downloads it (also Ctrl-O)"),
        CommandHelp(name: "win", aliases: ["w", "view"], usage: "/win <number or name>", summary: "Show another view (also Alt-1..9, Ctrl-N, Ctrl-P)"),
        CommandHelp(name: "mention", aliases: ["mentions"], usage: "/mention", summary: "Go to the next message that names you (also Ctrl-G)"),
        CommandHelp(name: "next", aliases: [], usage: "/next", summary: "Show the next view"),
        CommandHelp(name: "prev", aliases: [], usage: "/prev", summary: "Show the previous view"),
        CommandHelp(name: "close", aliases: [], usage: "/close", summary: "Close the current private conversation, or leave the room"),
        CommandHelp(name: "clear", aliases: [], usage: "/clear", summary: "Empty the current view"),
        CommandHelp(name: "bookmark", aliases: [], usage: "/bookmark <name>", summary: "Save this server as a bookmark (without the password)"),
        CommandHelp(name: "bookmarks", aliases: [], usage: "/bookmarks", summary: "List the bookmarks"),
        CommandHelp(name: "reconnect", aliases: [], usage: "/reconnect", summary: "Drop the connection and connect again"),
        CommandHelp(name: "sleep", aliases: [], usage: "/sleep <seconds>", summary: "Batch mode: wait before reading the next command"),
        CommandHelp(name: "wait", aliases: [], usage: "/wait", summary: "Batch mode: wait until the transfers are finished")
    ]

    public static func help(for name: String) -> CommandHelp? {
        let wanted = name.hasPrefix("/") ? String(name.dropFirst()) : name
        let lowered = wanted.lowercased()
        return help.first { $0.name == lowered || $0.aliases.contains(lowered) }
    }

    public static func parse(_ line: String) -> Input {
        let trimmed = trim(line)
        guard !trimmed.isEmpty else { return .empty }
        guard trimmed.hasPrefix("/") else { return .text(line) }
        // "//text" says "/text".
        if trimmed.hasPrefix("//") { return .text(String(trimmed.dropFirst())) }

        let body = trimmed.dropFirst()
        let nameEnd = body.firstIndex(of: " ") ?? body.endIndex
        let name = body[..<nameEnd].lowercased()
        let rest = trim(String(body[nameEnd...]))
        let argument: String? = rest.isEmpty ? nil : rest

        guard let entry = help(for: name) else {
            return .invalid("Unknown command /\(name). Type /help for the list.")
        }
        let usage = Input.invalid("Usage: \(entry.usage)")
        return parseChat(entry.name, rest: rest, argument: argument, usage: usage)
            ?? parsePages(entry.name, rest: rest, argument: argument, usage: usage)
            ?? parseClient(entry.name, rest: rest, argument: argument, usage: usage)
            ?? .invalid("Unknown command /\(name). Type /help for the list.")
    }

    private static func parseChat(_ name: String, rest: String, argument: String?, usage: Input) -> Input? {
        switch name {
        case "help": return .command(.help(argument))
        case "quit": return .command(.quit)
        case "rooms": return .command(.rooms)
        case "join": return .command(.join(argument))
        case "leave": return .command(.leave(argument))
        case "msg":
            let (first, remainder) = firstArgument(rest)
            guard let nick = first, !remainder.isEmpty else { return usage }
            return .command(.message(nick: nick, text: remainder))
        case "query":
            let (first, _) = firstArgument(rest)
            guard let nick = first else { return usage }
            return .command(.query(nick))
        case "me":
            guard let argument else { return usage }
            return .command(.action(argument))
        case "nick":
            guard let argument else { return usage }
            return .command(.nick(argument))
        case "status": return .command(.status(rest))
        case "topic": return .command(.topic(argument))
        case "who": return .command(.who)
        case "whois":
            let (first, _) = firstArgument(rest)
            guard let nick = first else { return usage }
            return .command(.whois(nick))
        case "broadcast":
            guard let argument else { return usage }
            return .command(.broadcast(argument))
        default:
            return nil
        }
    }

    private static func parsePages(_ name: String, rest: String, argument: String?, usage: Input) -> Input? {
        switch name {
        case "boards": return .command(.boards)
        case "threads": return .command(.threads(argument))
        case "read":
            guard let argument else { return usage }
            return .command(.read(argument))
        case "reply":
            guard let argument else { return usage }
            return .command(.reply(argument))
        case "post", "postfile":
            let parts = rest.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map { trim(String($0)) }
            guard parts.count == 3, !parts.contains(where: { $0.isEmpty }) else { return usage }
            return .command(name == "post" ? .post(board: parts[0], subject: parts[1], text: parts[2])
                                                 : .postFile(board: parts[0], subject: parts[1], path: parts[2]))
        case "files": return .command(.files(argument))
        case "cd":
            guard let argument else { return usage }
            return .command(.changeDirectory(unquote(argument)))
        case "search":
            let (folder, query) = searchArguments(rest)
            guard !query.isEmpty else { return usage }
            return .command(.search(folder: folder, query: query))
        case "info":
            guard let argument else { return .command(.serverInfo) }
            return .command(.fileInfo(unquote(argument)))
        case "get":
            let (first, remainder) = firstArgument(rest)
            guard let remote = first else { return usage }
            return .command(.get(remote: remote, local: remainder.isEmpty ? nil : unquote(remainder)))
        case "put":
            let (first, remainder) = firstArgument(rest)
            guard let local = first else { return usage }
            return .command(.put(local: local, remote: remainder.isEmpty ? nil : unquote(remainder)))
        case "transfers": return .command(.transfers)
        case "cancel": return .command(.cancel(argument.map(unquote)))
        case "chat":
            let parts = rest.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map { trim(String($0)) }
            let item = parts[0].isEmpty ? nil : unquote(parts[0])
            var place: String?
            var comment: String?
            if parts.count == 3 {
                place = parts[1]
                comment = parts[2]
            } else if parts.count == 2 {
                // Two parts: a room or a person, or else what to say. A comment that begins with # or @
                // takes the three parts: /chat 3 || @Ana look.
                if parts[1].hasPrefix("#") || parts[1].hasPrefix("@") { place = parts[1] } else { comment = parts[1] }
            }
            return .command(.chatAbout(item: item, place: place?.isEmpty == true ? nil : place,
                                       comment: comment?.isEmpty == true ? nil : comment))
        case "link": return .command(.link(argument.map(unquote)))
        case "open":
            let (first, remainder) = firstArgument(rest)
            let download = ["get", "download"].contains(remainder.lowercased())
            if first?.lowercased() == "get" && remainder.isEmpty { return .command(.open(nil, download: true)) }
            guard remainder.isEmpty || download else { return usage }
            return .command(.open(first, download: download))
        default:
            return nil
        }
    }

    private static func parseClient(_ name: String, rest: String, argument: String?, usage: Input) -> Input? {
        switch name {
        case "win":
            guard let argument else { return usage }
            return .command(.window(argument))
        case "mention": return .command(.nextMention)
        case "next": return .command(.nextWindow)
        case "prev": return .command(.previousWindow)
        case "close": return .command(.close)
        case "clear": return .command(.clear)
        case "bookmarks": return .command(.bookmarks)
        case "bookmark":
            guard let argument else { return usage }
            return .command(.bookmark(argument))
        case "reconnect": return .command(.reconnect)
        case "sleep":
            guard let argument, let seconds = Double(argument), seconds >= 0, seconds <= 3600 else { return usage }
            return .command(.sleep(seconds))
        case "wait": return .command(.wait)
        default:
            return nil
        }
    }

    /// A folder first, when what is typed looks like a path: `.`, `..`, or something that begins with `/`,
    /// `./` or `../`. A number would be ambiguous, and a name alone is a word to search.
    static func searchArguments(_ text: String) -> (folder: String?, query: String) {
        let (first, remainder) = firstArgument(text)
        guard let first, first == "." || first == ".." || first.hasPrefix("/") || first.hasPrefix("./") || first.hasPrefix("../") else {
            return (nil, unquote(text))
        }
        return (first, unquote(remainder))
    }

    /// The first argument of `text` and what follows it. The argument may be written between
    /// double quotes when it holds spaces (`"Jean Luc" hello`); `\"` stands for a quote inside.
    public static func firstArgument(_ text: String) -> (String?, String) {
        let text = trim(text)
        guard let first = text.first else { return (nil, "") }
        if first == "\"" {
            var value = ""
            var index = text.index(after: text.startIndex)
            var escaped = false
            while index < text.endIndex {
                let character = text[index]
                if escaped {
                    value.append(character)
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    let rest = trim(String(text[text.index(after: index)...]))
                    return (value.isEmpty ? nil : value, rest)
                } else {
                    value.append(character)
                }
                index = text.index(after: index)
            }
            // No closing quote: the quote is taken as an ordinary character.
        }
        if let space = text.firstIndex(of: " ") {
            return (String(text[..<space]), trim(String(text[space...])))
        }
        return (text, "")
    }

    /// Removes the double quotes around a whole argument.
    public static func unquote(_ text: String) -> String {
        guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else { return text }
        return String(text.dropFirst().dropLast())
    }

    public static func trim(_ text: String) -> String {
        var slice = Substring(text)
        while let first = slice.first, first == " " || first == "\t" || first == "\n" || first == "\r" { slice = slice.dropFirst() }
        while let last = slice.last, last == " " || last == "\t" || last == "\n" || last == "\r" { slice = slice.dropLast() }
        return String(slice)
    }
}
