// What the user types: text for the view shown, and commands.

import Foundation

extension Engine {
    public func submit(_ line: String) {
        // Whoever writes wants to see the answer: a conversation goes back to its end.
        if !current.fromTop { current.scroll = 0 }
        switch CommandParser.parse(line) {
        case .empty:
            break
        case .invalid(let message):
            fail(message)
        case .text(let text):
            submitText(text)
        case .command(let command):
            run(command)
        }
    }

    func requireOnline() -> Bool {
        if isOnline { return true }
        fail("Not connected.")
        return false
    }

    func submitText(_ text: String) {
        switch current.kind {
        case .chat(let id):
            guard requireOnline() else { return }
            send(.say(chat: id, text: text))
        case .conversation(let nick):
            sendPrivate(to: nick, text: text)
        case .boards:
            let trimmed = CommandParser.trim(text)
            guard Int(trimmed) != nil else {
                fail("Type a number of the list to open it, /reply <text> to answer, /help for the commands.")
                return
            }
            if case .threads = boardsPage { run(.read(trimmed)) } else { run(.threads(trimmed)) }
        case .files:
            let trimmed = CommandParser.trim(text)
            guard let number = Int(trimmed), number >= 1, number <= entries.count else {
                fail("Type a number of the list to open it, /get <number> to download, /help for the commands.")
                return
            }
            let entry = entries[number - 1]
            if entry.kind.isFolder { run(.files(entry.path)) } else { run(.fileInfo(entry.path)) }
        case .server:
            fail("This view takes commands only. /join a room or /msg somebody; /help for the list.")
        }
    }

    func sendPrivate(to nick: String, text: String) {
        guard requireOnline() else { return }
        guard let user = user(named: nick) else {
            fail("Nobody connected is called \"\(nick)\".")
            return
        }
        send(.privateMessage(userID: user.id, text: text))
        let target = buffer(.conversation(user.nick))
        for line in talkLines(text) {
            var line = line
            line.nick = ownNick
            line.own = true
            emit(line, to: target)
        }
    }

    func run(_ command: Command) {
        _ = runGeneral(command) || runRooms(command) || runPresence(command) || runBoards(command) || runFiles(command) || runShared(command) || runViews(command)
    }

    func leave(chat id: UInt32, tellServer: Bool) {
        wantedChats.removeAll { $0 == id }
        rooms[id] = nil
        if tellServer { send(.leaveChat(id)) }
        if let target = buffers.first(where: { $0.kind == .chat(id) }) { remove(target) }
        info("Left \(chatName(id)).")
    }

    /// A path of the server from what the user typed: a number of the list shown, a path
    /// relative to the folder shown, or nothing for that folder.
    func remotePath(for argument: String?) -> String {
        guard let argument, !argument.isEmpty else { return directory }
        if let number = Int(argument), number >= 1, number <= entries.count { return entries[number - 1].path }
        return Format.remotePath(argument, relativeTo: directory)
    }

    func openThread(_ thread: ThreadSummary) {
        currentThread = thread
        isReadingAgain = false
        pendingThreadText = nil
        pendingPosts = []
        send(.getThread(id: thread.id))
    }

    func listRooms() {
        if chatNames.isEmpty {
            info("The list of rooms is not known yet.")
            return
        }
        info("Public chat rooms:")
        for chat in chatNames {
            var line = Line(.info, "  \(chat.id)  \(chat.name)" + (wantedChats.contains(chat.id) ? "  (joined)" : ""))
            line.names = buffers.contains { $0.kind == .chat(chat.id) && unseenMentions(in: $0) > 0 }
            emit(line, to: current)
        }
    }

    func showHelp(_ name: String?) {
        if let name {
            guard let entry = CommandParser.help(for: name) else {
                fail("Unknown command \(name).")
                return
            }
            info(entry.usage)
            info("  " + entry.summary)
            if !entry.aliases.isEmpty { info("  Also: " + entry.aliases.map { "/" + $0 }.joined(separator: ", ")) }
            return
        }
        // Shown as a page would be: no time in front, the summary under a long usage.
        let target = current
        emit(Line(.heading, "Commands"), to: target)
        let column = 30
        for entry in CommandParser.help {
            if entry.usage.count <= column {
                emit(Line(.text, "  " + TextWidth.pad(entry.usage, to: column, marker: false) + "  " + entry.summary, hang: column + 4), to: target)
            } else {
                emit(Line(.text, "  " + entry.usage), to: target)
                emit(Line(.text, "  " + String(repeating: " ", count: column) + "  " + entry.summary, hang: column + 4), to: target)
            }
        }
        emit(Line(.text, ""), to: target)
        emit(Line(.text, "Text without a leading / is said in the room or conversation shown; //text says /text."), to: target)
        emit(Line(.text, "Keys: PgUp/PgDn scroll, Ctrl-N/Ctrl-P or Alt-1..9 change view, Ctrl-G goes to the next message that names you, "
            + "Ctrl-O opens the last thing shared in the view, "
            + "Tab completes a command, a nick or a file name (again: the next nick), "
            + "Ctrl-A/E/U/K/W edit the line, Up/Down recall it, Ctrl-L redraws, Ctrl-C quits.", hang: 6), to: target)
    }

    func showServerInfo() {
        let target = buffer(.server)
        guard !server.name.isEmpty || isOnline else {
            info("Not connected.", to: target)
            return
        }
        var rows: [(String, String)] = [("Server", server.name)]
        if !server.description.isEmpty { rows.append(("Description", server.description)) }
        rows.append(("Address", address))
        if !server.version.isEmpty { rows.append(("Version", server.version)) }
        if !server.host.isEmpty { rows.append(("Runs on", server.host)) }
        if let start = server.startTime { rows.append(("Uptime", Format.duration(clock().timeIntervalSince(start)))) }
        rows.append(("Files", "\(server.filesCount), \(Format.bytes(server.filesSize))"))
        if !server.keyExchange.isEmpty { rows.append(("Key exchange", server.keyExchange)) }
        if !server.cipher.isEmpty { rows.append(("Cipher", server.cipher)) }
        rows.append(("You", "\(ownNick) (user \(ownID))"))
        show(Details(title: "Server information", rows: rows), in: target)
    }

    func show(_ details: Details, in target: Buffer) {
        info(details.title + ":", to: target)
        let width = details.rows.map { TextWidth.width(of: $0.0) }.max() ?? 0
        for (label, value) in details.rows {
            info("  " + TextWidth.pad(label, to: width, marker: false) + "  " + TextWidth.sanitize(value), to: target)
        }
    }

    func cancelTransfers(_ argument: String?) {
        let active = transfers.filter { $0.isActive }
        guard !active.isEmpty else {
            fail("No transfer is running or waiting.")
            return
        }
        var chosen = active
        if let argument, argument.lowercased() != "all" {
            chosen = active.filter { "\($0.id)" == argument }
            if chosen.isEmpty { chosen = active.filter { $0.name == argument } }
            if chosen.isEmpty { chosen = active.filter { $0.name.lowercased() == argument.lowercased() } }
            guard !chosen.isEmpty else {
                fail("No transfer running or waiting is called \"\(argument)\". /cancel alone lists them.")
                return
            }
        }
        // Several, and nothing said that it was meant.
        guard chosen.count == 1 || argument?.lowercased() == "all" else {
            info("Several transfers are running or waiting. /cancel <number> stops one, /cancel all stops them:")
            for transfer in chosen { info(TextWidth.padLeft("\(transfer.id)", to: 4) + "  " + transfer.summary) }
            return
        }
        for transfer in chosen { send(.cancelTransfer(transfer.id)) }
    }

    /// Names of the transfers that can be cancelled.
    public func transferCompletions(for prefix: String) -> [String] {
        let lowered = prefix.lowercased()
        return transfers.filter { $0.isActive && $0.name.lowercased().hasPrefix(lowered) }.map { $0.name }
    }

    /// Part of `run`: returns false when the command is not one of its own.
    func runGeneral(_ command: Command) -> Bool {
        switch command {
        case .help(let name):
            showHelp(name)
        case .quit:
            send(.quit)
        case .serverInfo:
            show(buffer(.server))
            showServerInfo()
        case .transfers:
            if transfers.isEmpty { info("No transfer in this session.") }
            for transfer in transfers { info(transfer.summary) }
        case .cancel(let argument):
            cancelTransfers(argument)
        case .bookmarks:
            send(.listBookmarks)
        case .bookmark(let name):
            send(.saveBookmark(name))
        case .reconnect:
            send(.reconnect)
        case .sleep(let seconds):
            send(.sleep(seconds))
        case .wait:
            send(.waitTransfers)
        default:
            return false
        }
        return true
    }

    /// Part of `run`: returns false when the command is not one of its own.
    func runRooms(_ command: Command) -> Bool {
        switch command {
        case .rooms:
            if isOnline { send(.getChats) }
            listRooms()
        case .join(let argument):
            guard let argument else {
                listRooms()
                return true
            }
            guard requireOnline() else { return true }
            guard let id = chatID(for: argument) else {
                fail("No room is called \"\(argument)\". /rooms lists them.")
                return true
            }
            if wantedChats.contains(id), rooms[id] != nil {
                show(buffer(.chat(id)))
                return true
            }
            wantedChats.append(id)
            rooms[id] = Room()
            show(buffer(.chat(id)))
            send(.joinChat(id))
        case .leave(let argument):
            let id: UInt32?
            if let argument { id = chatID(for: argument) } else { id = currentChat() }
            guard let id, wantedChats.contains(id) else {
                fail(argument == nil ? "This view is not a chat room." : "You are not in a room called \"\(argument ?? "")\".")
                return true
            }
            leave(chat: id, tellServer: true)
        case .message(let nick, let text):
            sendPrivate(to: nick, text: text)
        case .query(let nick):
            guard let user = user(named: nick) else {
                fail("Nobody connected is called \"\(nick)\".")
                return true
            }
            show(buffer(.conversation(user.nick)))
        case .action(let text):
            guard requireOnline() else { return true }
            guard let id = currentChat() else {
                fail("/me works in a chat room.")
                return true
            }
            send(.action(chat: id, text: text))
        default:
            return false
        }
        return true
    }

    /// Part of `run`: returns false when the command is not one of its own.
    func runPresence(_ command: Command) -> Bool {
        switch command {
        case .nick(let name):
            guard requireOnline() else { return true }
            ownNick = name
            send(.setNick(name))
            info("You are now known as \(name).")
        case .status(let text):
            guard requireOnline() else { return true }
            send(.setStatus(text))
            info(text.isEmpty ? "Status cleared." : "Status set to: \(text)")
        case .topic(let text):
            guard let id = currentChat() else {
                fail("/topic works in a chat room.")
                return true
            }
            if let text {
                guard requireOnline() else { return true }
                send(.setTopic(chat: id, text: text))
            } else {
                let room = rooms[id]
                let topic = room?.topic ?? ""
                info(topic.isEmpty ? "No topic is set." : "Topic: \(topic)" + ((room?.topicBy ?? "").isEmpty ? "" : " (set by \(room?.topicBy ?? ""))"))
            }
        case .who:
            guard let id = currentChat() else {
                fail("/who works in a chat room.")
                return true
            }
            let list = users(inChat: id)
            info("\(list.count) in \(chatName(id)):")
            for user in list {
                let extras = [user.idle ? "idle" : "", user.status].filter { !$0.isEmpty }.joined(separator: ", ")
                info("  \(user.nick)" + (extras.isEmpty ? "" : " (\(extras))"))
            }
        case .whois(let nick):
            guard requireOnline() else { return true }
            guard let user = user(named: nick) else {
                fail("Nobody connected is called \"\(nick)\".")
                return true
            }
            send(.getUserInfo(user.id))
        case .broadcast(let text):
            guard requireOnline() else { return true }
            send(.broadcast(text))
        default:
            return false
        }
        return true
    }

    /// Part of `run`: returns false when the command is not one of its own.
    func runBoards(_ command: Command) -> Bool {
        switch command {
        case .boards:
            show(buffer(.boards))
            guard requireOnline() else { return true }
            pendingBoards = []
            hasAskedForBoards = true
            send(.getBoards)
        case .threads(let argument):
            show(buffer(.boards))
            guard requireOnline() else { return true }
            let name: String
            if let argument {
                if let number = Int(argument), number >= 1, number <= boards.count {
                    name = boards[number - 1].name
                } else if let found = boards.first(where: { $0.name.lowercased() == argument.lowercased() }) {
                    name = found.name
                } else if Int(argument) != nil, !boards.isEmpty {
                    fail("There is no board number \(argument).")
                    return true
                } else {
                    name = argument
                }
            } else if let listed = requestedBoard {
                name = listed
            } else {
                fail("Usage: /threads <board or number>. /boards lists them.")
                return true
            }
            requestedBoard = name
            pendingThreads = []
            send(.getThreads(board: name))
        case .read(let argument):
            show(buffer(.boards))
            guard requireOnline() else { return true }
            guard let number = Int(argument), number >= 1, number <= threads.count else {
                fail(threads.isEmpty ? "List the threads of a board first: /threads <board>." : "There is no thread number \(argument) in the list.")
                return true
            }
            openThread(threads[number - 1])
        case .reply(let text):
            guard requireOnline() else { return true }
            guard let thread = currentThread, boardsPage == .thread(thread.id) else {
                fail("Open a thread first: /read <number>.")
                return true
            }
            let subject = thread.subject.lowercased().hasPrefix("re:") ? thread.subject : "Re: " + thread.subject
            awaitingOwnReply = true
            send(.addPost(thread: thread.id, subject: subject, text: text))
            openThread(thread)
        case .post(let boardArgument, let subject, let text):
            guard requireOnline() else { return true }
            var name = boardArgument
            if let number = Int(boardArgument), number >= 1, number <= boards.count {
                name = boards[number - 1].name
            } else if let found = boards.first(where: { $0.name.lowercased() == boardArgument.lowercased() }) {
                name = found.name
            }
            send(.addThread(board: name, subject: subject, text: text))
            show(buffer(.boards))
            requestedBoard = name
            pendingThreads = []
            send(.getThreads(board: name))
        case .postFile(let board, let subject, let path):
            guard requireOnline() else { return true }
            switch PostFile.read(path) {
            case .success(let text): return runBoards(.post(board: board, subject: subject, text: text))
            case .failure(let problem): fail(problem.description)
            }
        default:
            return false
        }
        return true
    }

    /// Part of `run`: returns false when the command is not one of its own.
    func runFiles(_ command: Command) -> Bool {
        switch command {
        case .files(let argument):
            show(buffer(.files))
            guard requireOnline() else { return true }
            pendingEntries = []
            pendingSearch = nil
            hasAskedForFiles = true
            send(.listDirectory(remotePath(for: argument)))
        case .changeDirectory(let argument):
            run(.files(argument))
        case .search(let folder, let query):
            show(buffer(.files))
            guard requireOnline() else { return true }
            let path = folder.map { Format.remotePath($0, relativeTo: directory) }
            let search = Search(query: query, folder: path == "/" ? nil : path)
            pendingSearch = search
            pendingEntries = []
            lastSearch += 1
            send(.search(lastSearch, query: search.query, folder: search.folder))
        case .fileInfo(let argument):
            guard requireOnline() else { return true }
            send(.getFileInfo(remotePath(for: argument)))
        case .get(let remote, let local):
            guard requireOnline() else { return true }
            let path = remotePath(for: remote)
            let entry = entries.first(where: { $0.path == path })
            if let entry, entry.kind.isFolder {
                fail("\(path) is a folder: downloading a whole folder is not handled yet.")
                return true
            }
            send(.download(remote: path, local: local, size: entry?.size))
        case .put(let local, let remote):
            guard requireOnline() else { return true }
            send(.upload(local: local, remoteDirectory: remotePath(for: remote)))
        default:
            return false
        }
        return true
    }

    /// Part of `run`: returns false when the command is not one of its own.
    func runViews(_ command: Command) -> Bool {
        switch command {
        case .window(let argument):
            if let number = Int(argument) {
                guard number >= 1, number <= buffers.count else {
                    fail("There is no view number \(argument).")
                    return true
                }
                show(index: number - 1)
            } else {
                let lowered = argument.lowercased()
                let match = buffers.firstIndex { $0.tabName.lowercased() == lowered || $0.title.lowercased() == lowered }
                    ?? buffers.firstIndex { $0.tabName.lowercased().contains(lowered) }
                guard let index = match else {
                    fail("No view is called \"\(argument)\".")
                    return true
                }
                show(index: index)
            }
        case .nextMention:
            showNextMention()
        case .nextWindow:
            showNext()
        case .previousWindow:
            showPrevious()
        case .close:
            switch current.kind {
            case .conversation:
                remove(current)
                onChange?()
            case .chat(let id):
                leave(chat: id, tellServer: isOnline)
            default:
                fail("This view cannot be closed.")
            }
        case .clear:
            current.removeAllLines()
            forgetLostMentions(in: current)
            onChange?()
        default:
            return false
        }
        return true
    }
}
