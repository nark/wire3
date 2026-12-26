// What Tab does.

/// A file or a folder offered to complete a path of the server.
public struct PathCandidate: Equatable {
    public let name: String
    public let isFolder: Bool

    public init(name: String, isFolder: Bool) {
        self.name = name
        self.isFolder = isFolder
    }
}

/// The input line after a press of Tab. When several nicknames fit, the next ones give one after the other.
public struct TabResult: Equatable {
    public struct Choice: Equatable {
        public let nick: String
        public let text: String
        public let cursor: Int
    }

    public private(set) var text: String
    public private(set) var cursor: Int
    /// The nicknames that fit, when there are several.
    public let choices: [Choice]
    /// The one in the line; nil when the line only holds what they share.
    public private(set) var chosen: Int?

    init(text: String, cursor: Int) {
        self.text = text
        self.cursor = cursor
        choices = []
    }

    /// The only nickname; or what all share, when that says more than what is typed; or the first.
    init?(choices: [Choice], shared: (text: String, cursor: Int)?) {
        guard let first = choices.first else { return nil }
        (text, cursor) = choices.count > 1 ? shared ?? (first.text, first.cursor) : (first.text, first.cursor)
        self.choices = choices.count > 1 ? choices : []
        chosen = choices.count > 1 && shared == nil ? 0 : nil
    }

    /// True as long as nothing else was typed: another Tab then gives the next nickname.
    public func isStill(in editor: LineEditor) -> Bool {
        !choices.isEmpty && editor.cursor == cursor && editor.text == text
    }

    public mutating func next() {
        guard !choices.isEmpty else { return }
        let index = chosen.map { ($0 + 1) % choices.count } ?? 0
        chosen = index
        text = choices[index].text
        cursor = choices[index].cursor
    }

    /// The nicknames in one line, from the chosen one on: `Tab 2/3: [Bip] Zoé`.
    public var hint: String {
        let nicks = choices.map { $0.nick }
        guard let chosen else { return "Tab: " + nicks.joined(separator: "  ") }
        return "Tab \(chosen + 1)/\(nicks.count): " + (["[\(nicks[chosen])]"] + nicks[(chosen + 1)...]).joined(separator: "  ")
    }
}

/// Completes the name of a command, a nickname, the name of a file of the folder shown, or of a transfer.
public enum Completion {
    /// Commands whose first argument is a nick, and those whose first argument is a path of the server.
    static let nickCommands: Set<String> = ["msg", "query", "whois"]
    static let pathCommands: Set<String> = ["files", "cd", "info", "get"]

    /// The line once completed, or nil when there is nothing to add.
    /// - `/jo` becomes `/join `; `/book` becomes `/bookmark`, what `/bookmark` and `/bookmarks` share.
    /// - After `/msg`, `/query` and `/whois` a nick is completed, between quotes if it has spaces.
    /// - After `/files`, `/cd`, `/info` and `/get` a name of the folder shown is completed.
    /// - After `/cancel` the name of a transfer running or waiting is completed.
    /// - Anywhere else, nicknames are completed as in every client, after `@` or not.
    public static func tab(text: String, cursor: Int, nicks: (_ text: String, _ cursor: Int) -> NickCompletion?,
                           paths: (String) -> [PathCandidate] = { _ in [] },
                           transfers: (String) -> [String] = { _ in [] }) -> TabResult? {
        let line = String(text.prefix(cursor))
        let rest = String(text.dropFirst(cursor))
        func result(_ completed: String?) -> TabResult? {
            completed.map { TabResult(text: $0 + rest, cursor: $0.count) }
        }
        guard line.hasPrefix("/"), !line.hasPrefix("//") else { return completeText(text, cursor: cursor, nicks: nicks) }
        guard let space = line.firstIndex(of: " ") else { return result(completeCommand(line)) }

        let name = String(line[line.index(after: line.startIndex)..<space]).lowercased()
        guard let entry = CommandParser.help(for: name) else { return nil }
        var argumentStart = space
        while argumentStart < line.endIndex, line[argumentStart] == " " { argumentStart = line.index(after: argumentStart) }
        let head = String(line[..<argumentStart])
        let argument = String(line[argumentStart...])

        if pathCommands.contains(entry.name) {
            // `/files` takes the rest of the line as it is; the others accept a quoted name.
            return result(completePath(head: head, argument: argument, quotes: entry.name != "files", candidates: paths))
        }
        if entry.name == "cancel" {
            let typed = argument.hasPrefix("\"") ? String(argument.dropFirst()) : argument
            guard !typed.isEmpty, !typed.contains("\"") else { return nil }
            return result(completeName(head: head, typed: typed, names: transfers(typed), quotes: true, folders: []))
        }
        if nickCommands.contains(entry.name) {
            let isQuoted = argument.hasPrefix("\"")
            let typed = isQuoted ? String(argument.dropFirst()) : argument
            if isQuoted ? !typed.contains("\"") : !typed.contains(" ") {
                return completeNickArgument(head: head, typed: typed, rest: rest, nicks: nicks)
            }
        }
        // The words of a search are looked for as they are.
        guard entry.name != "search" else { return nil }
        return completeText(text, cursor: cursor, nicks: nicks)
    }

    /// A nickname in what is being written. At the start of a line, somebody spoken to: followed by `: `.
    static func completeText(_ text: String, cursor: Int, nicks: (String, Int) -> NickCompletion?) -> TabResult? {
        guard let found = nicks(text, cursor) else { return nil }
        let choices = found.nicks.map { nick -> TabResult.Choice in
            let applied = found.applying(nick)
            guard !found.hasAt, found.start == 0 else { return TabResult.Choice(nick: nick, text: applied.text, cursor: applied.cursor) }
            return TabResult.Choice(nick: nick, text: nick + ":" + applied.text.dropFirst(nick.count), cursor: applied.cursor + 1)
        }
        let typedStart = found.start + (found.hasAt ? 1 : 0)
        let shared = sharedPart(found.nicks, beyond: cursor - typedStart).map { part -> (text: String, cursor: Int) in
            let head = String(text.prefix(typedStart)) + part
            return (head + text.dropFirst(cursor), head.count)
        }
        return TabResult(choices: choices, shared: shared)
    }

    /// The nickname a command is about: as after `@`, which makes the whole of what is typed a nickname.
    static func completeNickArgument(head: String, typed: String, rest: String, nicks: (String, Int) -> NickCompletion?) -> TabResult? {
        let hasAt = typed.hasPrefix("@")
        let typed = hasAt ? String(typed.dropFirst()) : typed
        guard hasAt || !typed.isEmpty, let found = nicks("@" + typed, typed.count + 1) else { return nil }
        let choices = found.nicks.map { nick -> TabResult.Choice in
            let start = head + (nick.contains(" ") ? "\"" + nick + "\"" : nick) + " "
            return TabResult.Choice(nick: nick, text: start + (rest.first == " " ? String(rest.dropFirst()) : rest), cursor: start.count)
        }
        let shared = sharedPart(found.nicks, beyond: typed.count).map { part -> (text: String, cursor: Int) in
            let start = head + (part.contains(" ") ? "\"" : "") + part
            return (start + rest, start.count)
        }
        return TabResult(choices: choices, shared: shared)
    }

    /// What all the nicknames begin with, when it is longer than what is typed.
    private static func sharedPart(_ nicks: [String], beyond length: Int) -> String? {
        let common = commonPrefix(nicks)
        guard common.count > length, let first = nicks.first else { return nil }
        return String(first.prefix(common.count))
    }

    /// `/na` completed among the names of the commands; their short forms are tried only
    /// when no name begins that way.
    static func completeCommand(_ line: String) -> String? {
        let typed = String(line.dropFirst()).lowercased()
        guard !typed.isEmpty else { return nil }
        var matches = CommandParser.help.map { $0.name }.filter { $0.hasPrefix(typed) }
        if matches.isEmpty {
            matches = CommandParser.help.filter { entry in entry.aliases.contains { $0.hasPrefix(typed) } }.map { $0.name }
            // A short form stands for one command only: "/ls" becomes "/files".
            guard matches.count == 1 else { return nil }
        }
        if matches.count == 1 { return "/" + matches[0] + " " }
        let common = commonPrefix(matches)
        guard common.count > typed.count else { return nil }
        return "/" + String(common)
    }

    static func completePath(head: String, argument: String, quotes: Bool, candidates: (String) -> [PathCandidate]) -> String? {
        var typed = argument
        if quotes, typed.hasPrefix("\"") {
            typed = String(typed.dropFirst())
            // A closed quote: the name is complete, what follows is another argument.
            guard !typed.contains("\"") else { return nil }
        }
        guard !typed.isEmpty, !typed.contains("/") else { return nil }
        let found = candidates(typed)
        return completeName(head: head, typed: typed, names: found.map { $0.name }, quotes: quotes,
                            folders: Set(found.filter { $0.isFolder }.map { $0.name }))
    }

    /// `head` followed by the only name, or by what all names have in common.
    static func completeName(head: String, typed: String, names: [String], quotes: Bool, folders: Set<String>) -> String? {
        guard let first = names.first else { return nil }
        if names.count == 1 {
            let spaced = first.contains(" ")
            if spaced && quotes { return head + "\"" + first + "\" " }
            // A folder keeps the cursor after its slash, ready for what is inside.
            return head + first + (folders.contains(first) && !spaced ? "/" : " ")
        }
        let common = commonPrefix(names)
        guard common.count > typed.count else { return nil }
        let text = String(Array(first)[..<common.count])
        return head + (quotes && text.contains(" ") ? "\"" : "") + text
    }

    /// What all names begin with, compared without regard to case.
    static func commonPrefix(_ names: [String]) -> [Character] {
        guard let first = names.first else { return [] }
        var common = Array(first.lowercased())
        for name in names.dropFirst() {
            let other = Array(name.lowercased())
            var length = 0
            while length < common.count, length < other.count, common[length] == other[length] { length += 1 }
            common = Array(common[..<length])
        }
        return common
    }
}
