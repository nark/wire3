// Chat about a thread, a post, a file or a folder: what /chat, /link and /open do, and how a shared
// thing is shown in a chat. Nothing of it is copied: the message carries its title and a link, and
// each reader's client asks the server for the rest, with the reader's own rights.

import Foundation

extension Engine {
    // MARK: Showing

    /// The lines of a message said in a chat or a conversation: words as they are, and a block of two
    /// rows for each line that only shares something of this server.
    func talkLines(_ text: String, files: [String] = []) -> [Line] {
        guard text.contains("wired") || text.contains("WIRED") || text.contains("Wired") else {
            return textLines(Attachment.joining(files, to: text), kind: .say)
        }
        var lines: [Line] = []
        // Line by line, so that a script gets each one exactly as it was said.
        for said in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if case .shared(let title, let link)? = linkRule.pieces(said).first, linkRule.pieces(said).count == 1 {
                lines += sharedLines(said: said, title: title, link: link)
            } else {
                lines += textLines(said, kind: .say)
            }
        }
        if !files.isEmpty { lines += textLines(Attachment.joining(files, to: ""), kind: .say) }
        return lines
    }

    private func sharedLines(said: String, title: String?, link: SharedLink) -> [Line] {
        let title = title.map(clean)
        var number: Int
        if let index = sharedItems.firstIndex(where: { $0.link == link }) {
            number = sharedItems[index].number
            if let title, !title.isEmpty { sharedItems[index].title = title }
        } else {
            number = (sharedItems.last?.number ?? 0) + 1
            sharedItems.append(SharedItem(number: number, link: link, title: title, detail: nil))
        }
        // What the server says may have changed since: asked again. Batch mode asks only when told to.
        if loadsPages, isOnline { send(.resolveShared(number, link.target)) }
        guard let item = sharedItem(number) else { return [] }
        let mark = SharedMark(number: number, row: 0, said: clean(said), kind: link.kindWord, link: clean(link.string),
                              shownKind: item.kindWord)
        var first = Line(.say, item.shownTitle)
        first.shared = mark
        var second = Line(.say, detailText(item))
        second.shared = mark
        second.shared?.row = 1
        return [first, second]
    }

    func sharedItem(_ number: Int) -> SharedItem? {
        sharedItems.first { $0.number == number }
    }

    /// The second row of the block: where it is, who wrote it, and how to open it.
    func detailText(_ item: SharedItem) -> String {
        let open = "/open \(item.number)"
        let board = clean(item.board ?? "")
        let parent = item.path.map { path -> String in
            let folder = String(path.dropLast(Format.lastComponent(path).count + (path.hasSuffix("/") ? 1 : 0)))
            return folder.count > 1 && folder.hasSuffix("/") ? String(folder.dropLast()) : (folder.isEmpty ? "/" : folder)
        } ?? ""
        func replies(_ count: UInt32) -> String { count == 1 ? "1 reply" : "\(count) replies" }
        switch item.detail {
        case nil:
            return [item.path == nil ? board : clean(parent), open].filter { !$0.isEmpty }.joined(separator: " · ")
        case .thread(_, let nick, let date, let count)?:
            return [board, "Thread by \(clean(nick)) · \(dateText(date))", replies(count), open].filter { !$0.isEmpty }.joined(separator: " · ")
        case .post(_, let nick, let date)?:
            return [board, "Post by \(clean(nick)) · \(dateText(date))", open].filter { !$0.isEmpty }.joined(separator: " · ")
        case .file(let size)?:
            return "\(Format.bytes(size)) · \(clean(parent)) · \(open), \(open) get"
        case .folder(let count)?:
            return "\(count == 1 ? "1 item" : "\(count) items") · \(clean(parent)) · \(open)"
        case .gone?:
            return item.path == nil ? "This post no longer exists" : "This file no longer exists"
        case .notAllowed?:
            return "Content not available: " + (item.path == nil ? "You are not allowed to read this board." : "You are not allowed to see this file.")
        }
    }

    /// What the server says of a shared thing: its block is written again, wherever it is.
    func receiveShared(_ number: Int, _ detail: SharedDetail) {
        guard let index = sharedItems.firstIndex(where: { $0.number == number }) else { return }
        sharedItems[index].detail = detail
        let item = sharedItems[index]
        var changed = false
        for buffer in buffers {
            changed = buffer.update { line in
                guard line.shared?.number == number else { return false }
                line.shared?.shownKind = item.kindWord
                line.text = line.shared?.row == 0 ? item.shownTitle : detailText(item)
                return true
            } || changed
        }
        if changed { onChange?() }
    }

    // MARK: What the user names

    /// The thing a command names: a link, a path of the server, a number of the list shown (a thread, a
    /// post of the thread shown, a file), a number of something shared in a chat, or what the view shows.
    func sharedThing(_ argument: String?, command: String) -> (link: SharedLink, title: String?)? {
        if let argument, argument.lowercased().hasPrefix("wired") {
            guard let parsed = linkRule.parse(argument) else {
                fail("\(argument) is not a link to a thread, a post, a file or a folder.")
                return nil
            }
            if let server = parsed.server, server.lowercased() != linkServer?.lowercased() {
                fail("This link is for another server, \(clean(server)).")
                return nil
            }
            return (parsed.link, sharedItems.first { $0.link == parsed.link }?.titleToSay ?? knownTitle(parsed.link))
        }
        if let argument, argument.hasPrefix("/") { return file(Format.remotePath(argument, relativeTo: "/")) }

        switch current.kind {
        case .boards:
            if case .thread(let id) = boardsPage, let thread = currentThread, thread.id == id {
                guard let argument else { return threadLink(thread, post: nil) }
                guard let number = Int(argument), number >= 1, number <= shownPosts.count else {
                    fail("There is no post number \(argument) in this thread.")
                    return nil
                }
                guard number == 1 || shownPosts[number - 1] != nil else {
                    fail("This server does not say which post that is: /\(command) without a number names the thread.")
                    return nil
                }
                return threadLink(thread, post: number == 1 ? nil : shownPosts[number - 1])
            }
            if case .threads = boardsPage, let argument {
                guard let number = Int(argument), number >= 1, number <= threads.count else {
                    fail("There is no thread number \(argument) in the list.")
                    return nil
                }
                return threadLink(threads[number - 1], post: nil)
            }
            fail("Read a thread, or give the number of one in the list: /\(command) <number>.")
            return nil
        case .files:
            guard let argument else {
                guard shownSearch == nil, directory != "/" else {
                    fail("Give the number of a file or a folder of the list: /\(command) <number>.")
                    return nil
                }
                return file(directory)
            }
            return file(remotePath(for: argument))
        case .chat, .conversation, .server:
            if let argument, let number = Int(argument) {
                guard let item = sharedItem(number) else {
                    fail("Nothing shared has the number \(argument).")
                    return nil
                }
                return (item.link, item.titleToSay)
            }
            fail("Say what: a link, a path (/\(command) /Docs/notes.txt), or a number of the boards or the files view, from that view.")
            return nil
        }
    }

    private func threadLink(_ thread: ThreadSummary, post: String?) -> (link: SharedLink, title: String?) {
        (linkRule.make(.thread(board: thread.board, thread: thread.id.uppercased(), post: post?.uppercased()), nil), thread.subject)
    }

    private func file(_ path: String) -> (link: SharedLink, title: String?)? {
        guard path != "/" else {
            fail("The root folder cannot be shared: name a file or a folder.")
            return nil
        }
        return (linkRule.make(.file(path: path), nil), Format.lastComponent(path))
    }

    /// The subject of a thread already seen, for a link typed by the user.
    private func knownTitle(_ link: SharedLink) -> String? {
        switch link.target {
        case .thread(_, let id, _):
            return (threads + [currentThread].compactMap { $0 }).first { $0.id.uppercased() == id }?.subject
        case .file(let path):
            return Format.lastComponent(path)
        }
    }

    // MARK: Commands

    /// Part of `run`: returns false when the command is not one of its own.
    func runShared(_ command: Command) -> Bool {
        switch command {
        case .chatAbout(let item, let place, let comment):
            chat(about: item, place: place, comment: comment)
        case .link(let argument):
            guard let thing = sharedThing(argument, command: "link") else { return true }
            info(linkRule.make(thing.link.target, linkServer).string)
        case .open(let argument, let download):
            open(argument, download: download)
        default:
            return false
        }
        return true
    }

    private func chat(about argument: String?, place: String?, comment: String?) {
        guard requireOnline() else { return }
        guard let thing = sharedThing(argument, command: "chat") else { return }
        let line = linkRule.line(thing.title, thing.link)
        let text = comment.map { $0 + "\n" + line } ?? line

        if let place, place.hasPrefix("@") {
            let nick = CommandParser.unquote(CommandParser.trim(String(place.dropFirst())))
            guard let user = user(named: nick) else {
                fail("Nobody connected is called \"\(nick)\".")
                return
            }
            sendPrivate(to: user.nick, text: text)
            show(buffer(.conversation(user.nick)))
            return
        }
        var chat: UInt32?
        if let place {
            let name = CommandParser.trim(String(place.dropFirst(place.hasPrefix("#") ? 1 : 0)))
            guard let id = chatID(for: name), wantedChats.contains(id), rooms[id] != nil else {
                fail("You are not in a room called \"\(name)\". /join it first.")
                return
            }
            chat = id
        } else {
            switch current.kind {
            case .chat(let id): chat = id
            case .conversation(let nick):
                sendPrivate(to: nick, text: text)
                return
            default:
                switch lastTalk {
                case .chat(let id)? where rooms[id] != nil:
                    chat = id
                case .conversation(let nick)? where buffers.contains(where: { $0.kind == .conversation(nick) }):
                    sendPrivate(to: nick, text: text)
                    if let user = user(named: nick) { show(buffer(.conversation(user.nick))) }
                    return
                default:
                    chat = wantedChats.first { rooms[$0] != nil }
                }
            }
        }
        guard let chat else {
            fail("You are in no room: /join one, or give @nick.")
            return
        }
        send(.say(chat: chat, text: text))
        show(buffer(.chat(chat)))
    }

    /// Ctrl-O: opens the newest thing shared in the view shown.
    public func openNewestShared() {
        open(nil, download: false)
    }

    private func open(_ argument: String?, download: Bool) {
        var item: SharedItem?
        var link: SharedLink?
        if let argument, let number = Int(argument) {
            item = sharedItem(number)
            if item == nil {
                fail("Nothing shared has the number \(argument).")
                return
            }
        } else if let argument {
            guard let parsed = linkRule.parse(argument) else {
                fail("Usage: /open [number or link] [get]")
                return
            }
            if let server = parsed.server, server.lowercased() != linkServer?.lowercased() {
                fail("This link is for another server, \(clean(server)).")
                return
            }
            link = parsed.link
            item = sharedItems.first { $0.link == parsed.link }
        } else {
            guard let number = current.lines.last(where: { $0.shared != nil })?.shared?.number else {
                fail("Nothing was shared in this view. /open <number> opens what has that number.")
                return
            }
            item = sharedItem(number)
        }
        guard let target = item?.link.target ?? link?.target else { return }
        guard requireOnline() else { return }

        switch target {
        case .thread(let board, let id, let post):
            guard !download else {
                fail("Only a file can be downloaded.")
                return
            }
            guard let board else {
                fail("This link does not say the board of its thread.")
                return
            }
            show(buffer(.boards))
            requestedBoard = board
            postToReveal = post
            if let thread = threads.first(where: { $0.id.uppercased() == id && $0.board == board }) {
                openThread(thread)
            } else {
                threadToOpen = id
                openingShared = true
                pendingThreads = []
                send(.getThreads(board: board))
            }
        case .file(let path):
            if download {
                if case .folder? = item?.detail {
                    fail("\(path) is a folder: downloading a whole folder is not handled yet.")
                    return
                }
                var size: UInt64?
                if case .file(let known)? = item?.detail { size = known }
                send(.download(remote: path, local: nil, size: size))
                return
            }
            if case .folder? = item?.detail {
                run(.files(path))
                return
            }
            // Its folder, with it pointed out.
            fileToReveal = path
            let name = Format.lastComponent(path)
            let folder = String(path.dropLast(name.count))
            run(.files(folder.count > 1 ? String(folder.dropLast()) : "/"))
        }
    }

    /// After the listing of a folder asked for by /open: the shared file is pointed out.
    func revealFile(in lines: inout [Line]) -> String? {
        guard let wanted = fileToReveal else { return nil }
        fileToReveal = nil
        guard let index = entries.firstIndex(where: { $0.path == wanted }) else {
            return "This file no longer exists, or you are not allowed to see it."
        }
        // The heading comes first; entries follow in order.
        let id = newMentionID()
        lines[index + 1].mention = id
        buffer(.files).reveal = id
        let entry = entries[index]
        return entry.kind.isFolder
            ? "\(clean(entry.name)) is number \(index + 1): type \(index + 1) to open it."
            : "\(clean(entry.name)) is number \(index + 1): /get \(index + 1) downloads it."
    }
}
