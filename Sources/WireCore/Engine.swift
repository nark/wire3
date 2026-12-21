// The client itself, without network nor terminal: it takes what the user types and what
// the server says, keeps the views up to date, and says what must be sent.

import Foundation

public final class Engine {
    public enum Link: Equatable {
        case idle
        case connecting
        case online
        case offline
        case waiting(seconds: Double, attempt: Int)
        case refused
    }

    private struct Room {
        var users: [User] = []
        var topic = ""
        var topicBy = ""
        var listed = false
        var topicSeen = false
    }

    private enum BoardsPage: Equatable {
        case none
        case boards
        case threads(String)
        case thread(String)
    }

    // MARK: State

    public private(set) var buffers: [Buffer] = []
    public private(set) var currentIndex = 0
    public private(set) var link: Link = .idle
    public private(set) var server = ServerSummary()
    public private(set) var address = ""
    public private(set) var ownID: UInt32 = 0
    public private(set) var ownNick = ""
    public private(set) var chatNames: [(id: UInt32, name: String)] = []
    private var rooms: [UInt32: Room] = [:]
    /// Rooms to be in: joined again after a reconnection.
    public private(set) var wantedChats: [UInt32] = [1]

    public private(set) var boards: [Board] = []
    private var pendingBoards: [Board] = []
    public private(set) var threads: [ThreadSummary] = []
    private var pendingThreads: [ThreadSummary] = []
    private var boardsPage: BoardsPage = .none
    private var requestedBoard: String?
    public private(set) var currentThread: ThreadSummary?
    private var pendingThreadText: String?
    private var pendingPosts: [Post] = []
    private var awaitingOwnReply = false

    public private(set) var directory = "/"
    public private(set) var entries: [FileEntry] = []
    private var pendingEntries: [FileEntry] = []

    public private(set) var transfers: [TransferProgress] = []

    // MARK: Outputs

    /// Something to send or to do.
    public var onRequest: ((Request) -> Void)?
    /// A line was added to a view (batch mode prints it).
    public var onLine: ((Buffer, Line) -> Void)?
    /// Something that is shown changed.
    public var onChange: (() -> Void)?
    /// When true, every progress report of a transfer is written as a line (batch mode);
    /// otherwise only its start and its end are, the rest goes to the status line.
    public var progressLines = false
    public var clock: () -> Date = { Date() }

    public init() {
        buffers = [
            Buffer(kind: .server, title: "server"),
            Buffer(kind: .boards, title: "boards"),
            Buffer(kind: .files, title: "files")
        ]
        buffer(.boards).fromTop = true
        buffer(.files).fromTop = true
    }

    // MARK: Views

    public var current: Buffer { buffers[currentIndex] }

    private func buffer(_ kind: Buffer.Kind) -> Buffer {
        if let found = buffers.first(where: { $0.kind == kind }) { return found }
        let created: Buffer
        switch kind {
        case .chat(let id):
            created = Buffer(kind: kind, title: chatName(id))
            // Rooms come after the server view, before conversations and pages.
            let index = buffers.lastIndex(where: { if case .chat = $0.kind { return true } else { return $0.kind == .server } }).map { $0 + 1 } ?? 1
            insert(created, at: index)
        case .conversation(let nick):
            created = Buffer(kind: kind, title: nick)
            let index = buffers.firstIndex(where: { $0.kind == .boards }) ?? buffers.count
            insert(created, at: index)
        default:
            created = Buffer(kind: kind, title: "")
            buffers.append(created)
        }
        return created
    }

    private func insert(_ buffer: Buffer, at index: Int) {
        let shown = buffers.isEmpty ? nil : current
        buffers.insert(buffer, at: index)
        if let shown, let position = buffers.firstIndex(where: { $0 === shown }) { currentIndex = position }
    }

    private func remove(_ target: Buffer) {
        guard let index = buffers.firstIndex(where: { $0 === target }) else { return }
        let shown = current
        buffers.remove(at: index)
        if shown === target {
            currentIndex = max(0, min(index - 1, buffers.count - 1))
            current.unread = 0
        } else if let position = buffers.firstIndex(where: { $0 === shown }) {
            currentIndex = position
        }
    }

    public func show(index: Int) {
        guard index >= 0, index < buffers.count else { return }
        currentIndex = index
        current.unread = 0
        onChange?()
    }

    private func show(_ target: Buffer) {
        if let index = buffers.firstIndex(where: { $0 === target }) { show(index: index) }
    }

    public func showNext() { show(index: (currentIndex + 1) % buffers.count) }
    public func showPrevious() { show(index: (currentIndex + buffers.count - 1) % buffers.count) }

    private func emit(_ line: Line, to target: Buffer) {
        var line = line
        if line.time == nil, line.kind != .text, line.kind != .heading { line.time = clock() }
        target.append(line)
        if target !== current, line.kind == .say || line.kind == .action { target.unread += 1 }
        onLine?(target, line)
        onChange?()
    }

    private func info(_ text: String, to target: Buffer? = nil) {
        emit(Line(.info, text), to: target ?? current)
    }

    private func fail(_ text: String, to target: Buffer? = nil) {
        emit(Line(.error, text), to: target ?? current)
    }

    /// Empties a page and writes its new content; multi-line texts are split.
    private func page(_ target: Buffer, _ lines: [Line]) {
        target.removeAllLines()
        target.fromTop = true
        for line in lines { emit(line, to: target) }
        onChange?()
    }

    private func textLines(_ text: String, kind: Line.Kind = .text, indent: String = "") -> [Line] {
        TextWidth.sanitize(text, keepNewlines: true)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { Line(kind, indent + String($0), hang: kind == .text ? indent.count : 0) }
    }

    private func send(_ request: Request) {
        onRequest?(request)
    }

    // MARK: Names

    public func chatName(_ id: UInt32) -> String {
        chatNames.first(where: { $0.id == id })?.name ?? (id == 1 ? "Public Chat" : "Chat \(id)")
    }

    public func users(inChat id: UInt32) -> [User] {
        (rooms[id]?.users ?? []).sorted { $0.nick.lowercased() < $1.nick.lowercased() }
    }

    public func topic(ofChat id: UInt32) -> String { rooms[id]?.topic ?? "" }

    public func user(id: UInt32) -> User? {
        for room in rooms.values {
            if let found = room.users.first(where: { $0.id == id }) { return found }
        }
        return nil
    }

    /// Finds a connected user by nick: exact, then without regard to case, then by a
    /// beginning that only one nick has.
    public func user(named nick: String) -> User? {
        var all: [User] = []
        for id in rooms.keys.sorted() {
            for user in rooms[id]?.users ?? [] where !all.contains(where: { $0.id == user.id }) { all.append(user) }
        }
        if let exact = all.first(where: { $0.nick == nick }) { return exact }
        let lowered = nick.lowercased()
        if let insensitive = all.first(where: { $0.nick.lowercased() == lowered }) { return insensitive }
        let starting = all.filter { $0.nick.lowercased().hasPrefix(lowered) }
        return starting.count == 1 ? starting[0] : nil
    }

    private func nick(of id: UInt32) -> String {
        user(id: id)?.nick ?? "user \(id)"
    }

    /// Nicks that begin with `prefix` in the room shown (all known nicks elsewhere).
    public func nickCompletions(for prefix: String) -> [String] {
        let lowered = prefix.lowercased()
        var names: [String] = []
        if case .chat(let id) = current.kind {
            names = users(inChat: id).map { $0.nick }
        } else {
            for id in rooms.keys.sorted() { names.append(contentsOf: users(inChat: id).map { $0.nick }) }
        }
        var seen = Set<String>()
        return names.filter { $0.lowercased().hasPrefix(lowered) && seen.insert($0).inserted }
    }

    private func currentChat() -> UInt32? {
        if case .chat(let id) = current.kind { return id }
        return nil
    }

    private func chatID(for argument: String) -> UInt32? {
        if let number = UInt32(argument), chatNames.contains(where: { $0.id == number }) || number == 1 { return number }
        let lowered = argument.lowercased()
        if let exact = chatNames.first(where: { $0.name.lowercased() == lowered }) { return exact.id }
        let starting = chatNames.filter { $0.name.lowercased().hasPrefix(lowered) }
        return starting.count == 1 ? starting[0].id : nil
    }

    private var isOnline: Bool { link == .online }

    /// True once connected and in every room asked for: commands can be given.
    public var isSettled: Bool {
        isOnline && wantedChats.allSatisfy { rooms[$0]?.listed == true }
    }

    // MARK: What the user types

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

    private func requireOnline() -> Bool {
        if isOnline { return true }
        fail("Not connected.")
        return false
    }

    private func submitText(_ text: String) {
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

    private func sendPrivate(to nick: String, text: String) {
        guard requireOnline() else { return }
        guard let user = user(named: nick) else {
            fail("Nobody connected is called \"\(nick)\".")
            return
        }
        send(.privateMessage(userID: user.id, text: text))
        let target = buffer(.conversation(user.nick))
        emit(Line(.say, TextWidth.sanitize(text), nick: ownNick, own: true), to: target)
    }

    private func run(_ command: Command) {
        switch command {
        case .help(let name):
            showHelp(name)
        case .quit:
            send(.quit)
        case .rooms:
            if isOnline { send(.getChats) }
            listRooms()
        case .join(let argument):
            guard let argument else {
                listRooms()
                return
            }
            guard requireOnline() else { return }
            guard let id = chatID(for: argument) else {
                fail("No room is called \"\(argument)\". /rooms lists them.")
                return
            }
            if wantedChats.contains(id), rooms[id] != nil {
                show(buffer(.chat(id)))
                return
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
                return
            }
            leave(chat: id, tellServer: true)
        case .message(let nick, let text):
            sendPrivate(to: nick, text: text)
        case .query(let nick):
            guard let user = user(named: nick) else {
                fail("Nobody connected is called \"\(nick)\".")
                return
            }
            show(buffer(.conversation(user.nick)))
        case .action(let text):
            guard requireOnline() else { return }
            guard let id = currentChat() else {
                fail("/me works in a chat room.")
                return
            }
            send(.action(chat: id, text: text))
        case .nick(let name):
            guard requireOnline() else { return }
            ownNick = name
            send(.setNick(name))
            info("You are now known as \(name).")
        case .status(let text):
            guard requireOnline() else { return }
            send(.setStatus(text))
            info(text.isEmpty ? "Status cleared." : "Status set to: \(text)")
        case .topic(let text):
            guard let id = currentChat() else {
                fail("/topic works in a chat room.")
                return
            }
            if let text {
                guard requireOnline() else { return }
                send(.setTopic(chat: id, text: text))
            } else {
                let room = rooms[id]
                let topic = room?.topic ?? ""
                info(topic.isEmpty ? "No topic is set." : "Topic: \(topic)" + ((room?.topicBy ?? "").isEmpty ? "" : " (set by \(room?.topicBy ?? ""))"))
            }
        case .who:
            guard let id = currentChat() else {
                fail("/who works in a chat room.")
                return
            }
            let list = users(inChat: id)
            info("\(list.count) in \(chatName(id)):")
            for user in list {
                let extras = [user.idle ? "idle" : "", user.status].filter { !$0.isEmpty }.joined(separator: ", ")
                info("  \(user.nick)" + (extras.isEmpty ? "" : " (\(extras))"))
            }
        case .whois(let nick):
            guard requireOnline() else { return }
            guard let user = user(named: nick) else {
                fail("Nobody connected is called \"\(nick)\".")
                return
            }
            send(.getUserInfo(user.id))
        case .broadcast(let text):
            guard requireOnline() else { return }
            send(.broadcast(text))
        case .boards:
            show(buffer(.boards))
            guard requireOnline() else { return }
            pendingBoards = []
            send(.getBoards)
        case .threads(let argument):
            show(buffer(.boards))
            guard requireOnline() else { return }
            let name: String
            if let argument {
                if let number = Int(argument), number >= 1, number <= boards.count {
                    name = boards[number - 1].name
                } else if let found = boards.first(where: { $0.name.lowercased() == argument.lowercased() }) {
                    name = found.name
                } else if Int(argument) != nil, !boards.isEmpty {
                    fail("There is no board number \(argument).")
                    return
                } else {
                    name = argument
                }
            } else if let listed = requestedBoard {
                name = listed
            } else {
                fail("Usage: /threads <board or number>. /boards lists them.")
                return
            }
            requestedBoard = name
            pendingThreads = []
            send(.getThreads(board: name))
        case .read(let argument):
            show(buffer(.boards))
            guard requireOnline() else { return }
            guard let number = Int(argument), number >= 1, number <= threads.count else {
                fail(threads.isEmpty ? "List the threads of a board first: /threads <board>." : "There is no thread number \(argument) in the list.")
                return
            }
            openThread(threads[number - 1])
        case .reply(let text):
            guard requireOnline() else { return }
            guard let thread = currentThread, boardsPage == .thread(thread.id) else {
                fail("Open a thread first: /read <number>.")
                return
            }
            let subject = thread.subject.lowercased().hasPrefix("re:") ? thread.subject : "Re: " + thread.subject
            awaitingOwnReply = true
            send(.addPost(thread: thread.id, subject: subject, text: text))
            openThread(thread)
        case .post(let boardArgument, let subject, let text):
            guard requireOnline() else { return }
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
        case .files(let argument):
            show(buffer(.files))
            guard requireOnline() else { return }
            pendingEntries = []
            send(.listDirectory(remotePath(for: argument)))
        case .changeDirectory(let argument):
            run(.files(argument))
        case .fileInfo(let argument):
            guard requireOnline() else { return }
            send(.getFileInfo(remotePath(for: argument)))
        case .serverInfo:
            show(buffer(.server))
            showServerInfo()
        case .get(let remote, let local):
            guard requireOnline() else { return }
            let path = remotePath(for: remote)
            let entry = entries.first(where: { $0.path == path })
            if let entry, entry.kind.isFolder {
                fail("\(path) is a folder: downloading a whole folder is not handled yet.")
                return
            }
            send(.download(remote: path, local: local, size: entry?.size))
        case .put(let local, let remote):
            guard requireOnline() else { return }
            send(.upload(local: local, remoteDirectory: remotePath(for: remote)))
        case .transfers:
            if transfers.isEmpty { info("No transfer in this session.") }
            for transfer in transfers { info(transfer.summary) }
        case .window(let argument):
            if let number = Int(argument) {
                guard number >= 1, number <= buffers.count else {
                    fail("There is no view number \(argument).")
                    return
                }
                show(index: number - 1)
            } else {
                let lowered = argument.lowercased()
                let match = buffers.firstIndex { $0.tabName.lowercased() == lowered || $0.title.lowercased() == lowered }
                    ?? buffers.firstIndex { $0.tabName.lowercased().contains(lowered) }
                guard let index = match else {
                    fail("No view is called \"\(argument)\".")
                    return
                }
                show(index: index)
            }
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
            onChange?()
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
        }
    }

    private func leave(chat id: UInt32, tellServer: Bool) {
        wantedChats.removeAll { $0 == id }
        rooms[id] = nil
        if tellServer { send(.leaveChat(id)) }
        if let target = buffers.first(where: { $0.kind == .chat(id) }) { remove(target) }
        info("Left \(chatName(id)).")
    }

    /// A path of the server from what the user typed: a number of the list shown, a path
    /// relative to the folder shown, or nothing for that folder.
    private func remotePath(for argument: String?) -> String {
        guard let argument, !argument.isEmpty else { return directory }
        if let number = Int(argument), number >= 1, number <= entries.count { return entries[number - 1].path }
        return Format.remotePath(argument, relativeTo: directory)
    }

    private func openThread(_ thread: ThreadSummary) {
        currentThread = thread
        pendingThreadText = nil
        pendingPosts = []
        send(.getThread(id: thread.id))
    }

    private func listRooms() {
        if chatNames.isEmpty {
            info("The list of rooms is not known yet.")
            return
        }
        info("Public chat rooms:")
        for chat in chatNames {
            info("  \(chat.id)  \(chat.name)" + (wantedChats.contains(chat.id) ? "  (joined)" : ""))
        }
    }

    private func showHelp(_ name: String?) {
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
        emit(Line(.text, "Keys: PgUp/PgDn scroll, Ctrl-N/Ctrl-P or Alt-1..9 change view, Tab completes a nick, "
            + "Ctrl-A/E/U/K/W edit the line, Up/Down recall it, Ctrl-L redraws, Ctrl-C quits.", hang: 6), to: target)
    }

    private func showServerInfo() {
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

    private func show(_ details: Details, in target: Buffer) {
        info(details.title + ":", to: target)
        let width = details.rows.map { TextWidth.width(of: $0.0) }.max() ?? 0
        for (label, value) in details.rows {
            info("  " + TextWidth.pad(label, to: width, marker: false) + "  " + TextWidth.sanitize(value), to: target)
        }
    }

    // MARK: What the application reports

    /// A message of the application itself (bookmark saved, local file missing).
    public func note(_ text: String, isError: Bool = false) {
        if isError { fail(text) } else { info(text) }
    }

    /// A key that scrolls the view shown, by `rows`: positive towards older lines (page up).
    public func scroll(by rows: Int) {
        let target = current
        target.scroll = max(0, target.fromTop ? target.scroll - rows : target.scroll + rows)
        onChange?()
    }

    // MARK: What the server says

    public func receive(_ event: ServerEvent) {
        switch event {
        case .connecting(let address):
            self.address = address
            link = .connecting
            info("Connecting to \(address)...", to: buffer(.server))
        case .connected(let summary, let userID, let nick):
            link = .online
            server = summary
            ownID = userID
            ownNick = nick
            rooms.removeAll()
            let target = buffer(.server)
            info("Connected to \(summary.name.isEmpty ? address : summary.name) as \(nick).", to: target)
            if !summary.keyExchange.isEmpty { info("Key exchange: \(summary.keyExchange).", to: target) }
            send(.getChats)
            for id in wantedChats {
                rooms[id] = Room()
                _ = buffer(.chat(id))
                send(.joinChat(id))
            }
            send(.subscribeBoards)
            // The first room is what a user wants to see on arrival.
            if current.kind == .server, let first = wantedChats.first { show(buffer(.chat(first))) }
        case .notice(let text):
            info(text, to: buffer(.server))
        case .connectionLost(let reason):
            link = .offline
            for id in rooms.keys { rooms[id]?.users = [] }
            let text = "Connection lost" + (reason.isEmpty ? "." : ": \(reason)")
            fail(text, to: buffer(.server))
            if current.kind != .server { fail(text) }
        case .connectFailed(let reason):
            link = .offline
            fail("Could not connect" + (reason.isEmpty ? "." : ": \(reason)"), to: buffer(.server))
        case .reconnecting(let seconds, let attempt):
            link = .waiting(seconds: seconds, attempt: attempt)
            info("Trying again in \(Format.duration(seconds)) (attempt \(attempt)).", to: buffer(.server))
        case .connectionRefused(let lines):
            link = .refused
            let target = buffer(.server)
            for line in lines { fail(line, to: target) }
            show(target)
        case .serverInfo(let summary):
            var updated = summary
            if updated.keyExchange.isEmpty { updated.keyExchange = server.keyExchange }
            if updated.cipher.isEmpty { updated.cipher = server.cipher }
            server = updated

        case .chatList(let id, let name), .chatCreated(let id, let name):
            let clean = TextWidth.sanitize(name)
            if let index = chatNames.firstIndex(where: { $0.id == id }) {
                chatNames[index].name = clean
            } else {
                chatNames.append((id, clean))
                chatNames.sort { $0.id < $1.id }
            }
            buffers.first(where: { $0.kind == .chat(id) })?.title = clean
            if case .chatCreated = event { info("A room was created: \(clean).", to: buffer(.server)) }
        case .chatListDone:
            break
        case .chatDeleted(let id):
            let name = chatName(id)
            chatNames.removeAll { $0.id == id }
            if wantedChats.contains(id) { leave(chat: id, tellServer: false) }
            info("The room \(name) was deleted.", to: buffer(.server))

        case .userList(let chat, let user):
            guard rooms[chat] != nil else { return }
            upsert(user, in: chat)
        case .userListDone(let chat):
            guard rooms[chat] != nil else { return }
            rooms[chat]?.listed = true
            let count = rooms[chat]?.users.count ?? 0
            info("You are in \(chatName(chat)) with \(max(0, count - 1)) other\(count == 2 ? "" : "s").", to: buffer(.chat(chat)))
        case .userJoin(let chat, let user):
            guard rooms[chat] != nil else { return }
            upsert(user, in: chat)
            if user.id != ownID { info("\(clean(user.nick)) joined.", to: buffer(.chat(chat))) }
        case .userLeave(let chat, let id):
            guard let room = rooms[chat] else { return }
            let name = room.users.first(where: { $0.id == id })?.nick ?? "user \(id)"
            rooms[chat]?.users.removeAll { $0.id == id }
            if id != ownID { info("\(name) left.", to: buffer(.chat(chat))) }
        case .userStatus(let chat, let user):
            guard let room = rooms[chat] else { return }
            let old = room.users.first(where: { $0.id == user.id })
            upsert(user, in: chat)
            let newNick = clean(user.nick)
            if let old, old.nick != newNick {
                info("\(old.nick) is now known as \(newNick).", to: buffer(.chat(chat)))
                if user.id == ownID { ownNick = newNick }
                if let conversation = buffers.first(where: { $0.kind == .conversation(old.nick) }),
                   !buffers.contains(where: { $0.kind == .conversation(newNick) }) {
                    conversation.kind = .conversation(newNick)
                    conversation.title = newNick
                }
            }
        case .userRemoved(let chat, let id, let by, let reason, let how):
            guard let room = rooms[chat] else { return }
            let name = room.users.first(where: { $0.id == id })?.nick ?? "user \(id)"
            let byText = by.flatMap { byID in room.users.first(where: { $0.id == byID })?.nick }.map { " by \($0)" } ?? ""
            let reasonText = reason.isEmpty ? "" : ": \(clean(reason))"
            rooms[chat]?.users.removeAll { $0.id == id }
            let subject = id == ownID ? "You were" : "\(name) was"
            info("\(subject) \(how)\(byText)\(reasonText).", to: buffer(.chat(chat)))
        case .topic(let chat, let nick, let text):
            guard rooms[chat] != nil else { return }
            let topic = clean(text)
            // The first topic received after joining is the one in place, not a change.
            let changed = rooms[chat]?.topicSeen == true && rooms[chat]?.topic != topic
            rooms[chat]?.topicSeen = true
            rooms[chat]?.topic = topic
            rooms[chat]?.topicBy = clean(nick)
            if topic.isEmpty { return }
            info(changed ? "\(clean(nick)) changed the topic to: \(topic)" : "Topic: \(topic) (set by \(clean(nick)))", to: buffer(.chat(chat)))
        case .say(let chat, let userID, let text):
            guard rooms[chat] != nil else { return }
            let user = self.user(id: userID)
            for line in textLines(text, kind: .say) {
                var line = line
                line.nick = user?.nick ?? "user \(userID)"
                line.tint = user?.tint ?? .plain
                line.own = userID == ownID
                emit(line, to: buffer(.chat(chat)))
            }
        case .action(let chat, let userID, let text):
            guard rooms[chat] != nil else { return }
            let user = self.user(id: userID)
            emit(Line(.action, clean(text), nick: user?.nick ?? "user \(userID)", tint: user?.tint ?? .plain, own: userID == ownID),
                 to: buffer(.chat(chat)))
        case .privateMessage(let userID, let text):
            let user = self.user(id: userID)
            let name = user?.nick ?? "user \(userID)"
            let target = buffer(.conversation(name))
            for line in textLines(text, kind: .say) {
                var line = line
                line.nick = name
                line.tint = user?.tint ?? .plain
                emit(line, to: target)
            }
        case .broadcast(let userID, let text):
            let line = "Broadcast from \(nick(of: userID)): \(clean(text))"
            info(line, to: buffer(.server))
            if current.kind != .server { info(line) }

        case .boardList(let board):
            pendingBoards.append(Board(name: clean(board.name), readable: board.readable, writable: board.writable))
        case .boardListDone:
            boards = pendingBoards.sorted { $0.name.lowercased() < $1.name.lowercased() }
            pendingBoards = []
            boardsPage = .boards
            var lines = [Line(.heading, "Boards")]
            if boards.isEmpty { lines.append(Line(.text, "  (no board)")) }
            for (index, board) in boards.enumerated() {
                let rights = board.writable ? "" : (board.readable ? "  (read only)" : "  (no access)")
                lines.append(Line(.text, TextWidth.padLeft("\(index + 1)", to: 4) + "  " + board.name + rights))
            }
            lines.append(Line(.text, ""))
            lines.append(Line(.text, "Type a number to list the threads of a board."))
            page(buffer(.boards), lines)
        case .threadList(let thread):
            pendingThreads.append(cleaned(thread))
        case .threadListDone:
            threads = pendingThreads.sorted { ($0.latestReplyDate ?? $0.date ?? .distantPast) > ($1.latestReplyDate ?? $1.date ?? .distantPast) }
            pendingThreads = []
            let board = requestedBoard ?? threads.first?.board ?? ""
            boardsPage = .threads(board)
            var lines = [Line(.heading, "Board: \(board)")]
            if threads.isEmpty { lines.append(Line(.text, "  (no thread)")) }
            for (index, thread) in threads.enumerated() {
                let replies = thread.replies == 1 ? "1 reply" : "\(thread.replies) replies"
                lines.append(Line(.text, TextWidth.padLeft("\(index + 1)", to: 4) + "  " + thread.subject))
                lines.append(Line(.text, "      by \(thread.nick), \(dateText(thread.date)), \(replies)"))
            }
            lines.append(Line(.text, ""))
            lines.append(Line(.text, "Type a number to read a thread; /post \(board) | subject | text starts one; /boards goes back."))
            page(buffer(.boards), lines)
        case .thread(let id, let text):
            guard currentThread?.id == id else { return }
            pendingThreadText = text
            pendingPosts = []
        case .post(let thread, let post):
            guard currentThread?.id == thread else { return }
            pendingPosts.append(post)
        case .postListDone(let id):
            guard let thread = currentThread, thread.id == id else { return }
            boardsPage = .thread(id)
            var lines = [Line(.heading, thread.subject)]
            lines.append(Line(.text, "Board: \(thread.board)"))
            lines.append(Line(.text, ""))
            lines.append(Line(.heading, "\(thread.nick), \(dateText(thread.date))"))
            lines.append(contentsOf: textLines(pendingThreadText ?? "", indent: "  "))
            for post in pendingPosts {
                lines.append(Line(.text, ""))
                lines.append(Line(.heading, "\(clean(post.nick)), \(dateText(post.date))"))
                lines.append(contentsOf: textLines(post.text, indent: "  "))
            }
            lines.append(Line(.text, ""))
            lines.append(Line(.text, "/reply <text> answers; /threads goes back to the list."))
            pendingThreadText = nil
            pendingPosts = []
            page(buffer(.boards), lines)
        case .threadAdded(let thread):
            let thread = cleaned(thread)
            info("New thread in \(thread.board): \"\(thread.subject)\" by \(thread.nick).", to: buffer(.boards))
        case .threadChanged(let id, let board, let subject, _, let nick):
            if let current = currentThread, current.id == id, boardsPage == .thread(id) {
                if awaitingOwnReply {
                    awaitingOwnReply = false
                } else {
                    openThread(current)
                }
                return
            }
            guard let nick else { return }
            info("New reply in \(clean(board)): \"\(clean(subject))\" by \(clean(nick)).", to: buffer(.boards))

        case .fileList(let entry):
            pendingEntries.append(entry)
        case .fileListDone(let path, let available):
            directory = path.isEmpty ? "/" : path
            entries = pendingEntries.sorted { $0.name.lowercased() < $1.name.lowercased() }
            pendingEntries = []
            var lines = [Line(.heading, "Files: \(clean(directory))")]
            if entries.isEmpty { lines.append(Line(.text, "  (empty)")) }
            for (index, entry) in entries.enumerated() {
                let size = entry.kind.isFolder
                    ? (entry.itemCount == 1 ? "1 item" : "\(entry.itemCount) items")
                    : Format.bytes(entry.size)
                lines.append(Line(.text, TextWidth.padLeft("\(index + 1)", to: 4) + "  "
                    + TextWidth.pad(entry.kind.label, to: 7, marker: false) + " "
                    + TextWidth.padLeft(size, to: 10) + "  "
                    + clean(entry.name) + (entry.kind.isFolder ? "/" : "")))
            }
            lines.append(Line(.text, ""))
            let room = available >= 1024 ? "\(Format.bytes(available)) available. " : ""
            lines.append(Line(.text, "\(room)Type a number to open; /get <number> downloads; /cd .. goes up; /put <local file> uploads here."))
            page(buffer(.files), lines)
        case .fileInfo(let details):
            show(details, in: buffer(.files))
        case .userInfo(let details):
            show(details, in: current)

        case .error(let name, let text):
            let detail = clean(text)
            let short = name.hasPrefix("wired.error.") ? String(name.dropFirst("wired.error.".count)).replacingOccurrences(of: "_", with: " ") : name
            fail("Server error: \(short)" + (detail.isEmpty || detail == name ? "" : " (\(detail))"))
        case .transfer(let progress):
            receive(progress)
        }
    }

    private func receive(_ progress: TransferProgress) {
        let previous = transfers.first(where: { $0.id == progress.id })
        if let index = transfers.firstIndex(where: { $0.id == progress.id }) {
            transfers[index] = progress
        } else {
            transfers.append(progress)
        }
        let target = buffer(.files)
        switch progress.state {
        case .failed:
            fail(progress.summary, to: target)
            if current !== target { fail(progress.summary) }
        case .finished:
            info(progress.summary, to: target)
            if current !== target { info(progress.summary) }
        case .running:
            if progressLines || previous?.state != .running {
                if previous?.state != .running, progress.resumedFrom > 0 {
                    info("\(progress.verb) \(progress.name): resuming at \(Format.bytes(progress.resumedFrom))", to: target)
                }
                info(progress.summary, to: target)
            } else {
                onChange?()
            }
        case .starting, .queued:
            if previous?.state != progress.state { info(progress.summary, to: target) }
        }
    }

    private func upsert(_ user: User, in chat: UInt32) {
        var user = user
        user.nick = clean(user.nick)
        user.status = clean(user.status)
        if let index = rooms[chat]?.users.firstIndex(where: { $0.id == user.id }) {
            rooms[chat]?.users[index] = user
        } else {
            rooms[chat]?.users.append(user)
        }
    }

    private func clean(_ text: String) -> String { TextWidth.sanitize(text) }

    private func cleaned(_ thread: ThreadSummary) -> ThreadSummary {
        var thread = thread
        thread.subject = clean(thread.subject)
        thread.nick = clean(thread.nick)
        thread.board = clean(thread.board)
        return thread
    }

    // MARK: Dates

    public var timeZone = TimeZone.current

    private func components(_ date: Date) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    }

    private func two(_ value: Int?) -> String {
        let value = value ?? 0
        return value < 10 ? "0\(value)" : "\(value)"
    }

    /// `HH:MM`, as shown in front of the lines of a conversation.
    public func timeText(_ date: Date) -> String {
        let parts = components(date)
        return "\(two(parts.hour)):\(two(parts.minute))"
    }

    /// `YYYY-MM-DD HH:MM`.
    public func dateText(_ date: Date?) -> String {
        guard let date else { return "unknown date" }
        let parts = components(date)
        return "\(parts.year ?? 0)-\(two(parts.month))-\(two(parts.day)) \(two(parts.hour)):\(two(parts.minute))"
    }

    // MARK: What the screen shows

    /// The first line of the screen: the server, the view, the topic.
    public var titleText: String {
        let name = server.name.isEmpty ? (address.isEmpty ? "wire" : address) : server.name
        switch current.kind {
        case .server:
            return name
        case .chat(let id):
            let topic = rooms[id]?.topic ?? ""
            return "\(name) | #\(current.title)" + (topic.isEmpty ? "" : " | \(topic)")
        case .conversation(let nick):
            return "\(name) | private conversation with \(nick)"
        case .boards:
            return "\(name) | boards"
        case .files:
            return "\(name) | files: \(directory)"
        }
    }

    /// The state of the link, in a few words.
    public var linkText: String {
        switch link {
        case .idle: return "not connected"
        case .connecting: return "connecting..."
        case .online: return ownNick
        case .offline: return "DISCONNECTED"
        case .waiting(let seconds, let attempt): return "DISCONNECTED, retry \(attempt) in \(Format.duration(seconds))"
        case .refused: return "CONNECTION REFUSED"
        }
    }

    /// The views as shown in the status line: `[1:server] 2:#Public Chat 3:@Ana(2)`.
    public var tabsText: String {
        var parts: [String] = []
        for (index, buffer) in buffers.enumerated() {
            var text = "\(index + 1):\(buffer.tabName)"
            if buffer.unread > 0 { text += "(\(buffer.unread))" }
            parts.append(index == currentIndex ? "[\(text)]" : text)
        }
        return parts.joined(separator: " ")
    }

    /// Unread private messages, all conversations together.
    public var unreadPrivate: Int {
        buffers.reduce(0) { total, buffer in
            if case .conversation = buffer.kind { return total + buffer.unread }
            return total
        }
    }

    /// The transfer to show in the status line, if one is running.
    public var activeTransfer: TransferProgress? {
        transfers.last(where: { $0.isActive })
    }

    /// The users to list beside the view shown, nil when it has none.
    public var sidebarUsers: [User]? {
        if case .chat(let id) = current.kind { return users(inChat: id) }
        return nil
    }
}
