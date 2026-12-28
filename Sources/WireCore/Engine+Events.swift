// What the server says: each event updates the views.

import Foundation

extension Engine {
    public func receive(_ event: ServerEvent) {
        _ = receiveLink(event) || receiveRooms(event) || receiveTalk(event) || receiveBoards(event) || receiveFiles(event)
    }

    func receive(_ progress: TransferProgress) {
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
        case .finished, .cancelled:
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

    func upsert(_ user: User, in chat: UInt32) {
        var user = user
        user.nick = clean(user.nick)
        user.status = clean(user.status)
        if let index = rooms[chat]?.users.firstIndex(where: { $0.id == user.id }) {
            rooms[chat]?.users[index] = user
        } else {
            rooms[chat]?.users.append(user)
        }
    }

    func clean(_ text: String) -> String { TextWidth.sanitize(text) }

    func cleaned(_ thread: ThreadSummary) -> ThreadSummary {
        var thread = thread
        thread.subject = clean(thread.subject)
        thread.nick = clean(thread.nick)
        thread.board = clean(thread.board)
        return thread
    }

    /// Part of `receive`: returns false when the event is not one of its own.
    func receiveLink(_ event: ServerEvent) -> Bool {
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
            hasAskedForBoards = false
            hasAskedForFiles = false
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
            loadPageIfNeeded()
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
        default:
            return false
        }
        return true
    }

    /// Part of `receive`: returns false when the event is not one of its own.
    func receiveRooms(_ event: ServerEvent) -> Bool {
        switch event {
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
            guard rooms[chat] != nil else { return true }
            upsert(user, in: chat)
        case .userListDone(let chat):
            guard rooms[chat] != nil else { return true }
            rooms[chat]?.listed = true
            let count = rooms[chat]?.users.count ?? 0
            info("You are in \(chatName(chat)) with \(max(0, count - 1)) other\(count == 2 ? "" : "s").", to: buffer(.chat(chat)))
        case .userJoin(let chat, let user):
            guard rooms[chat] != nil else { return true }
            upsert(user, in: chat)
            if user.id != ownID { info("\(clean(user.nick)) joined.", to: buffer(.chat(chat))) }
        case .userLeave(let chat, let id):
            guard let room = rooms[chat] else { return true }
            let name = room.users.first(where: { $0.id == id })?.nick ?? "user \(id)"
            rooms[chat]?.users.removeAll { $0.id == id }
            if id != ownID { info("\(name) left.", to: buffer(.chat(chat))) }
        case .userStatus(let chat, let user):
            // The server also reports the status of connections that are not in the room
            // (the one a transfer runs on): only who is in the room is kept.
            guard let room = rooms[chat], let old = room.users.first(where: { $0.id == user.id }) else { return true }
            upsert(user, in: chat)
            let newNick = clean(user.nick)
            if old.nick != newNick {
                info("\(old.nick) is now known as \(newNick).", to: buffer(.chat(chat)))
                if user.id == ownID { ownNick = newNick }
                if let conversation = buffers.first(where: { $0.kind == .conversation(old.nick) }),
                   !buffers.contains(where: { $0.kind == .conversation(newNick) }) {
                    conversation.kind = .conversation(newNick)
                    conversation.title = newNick
                }
            }
        case .userRemoved(let chat, let id, let by, let reason, let how):
            guard let room = rooms[chat] else { return true }
            let name = room.users.first(where: { $0.id == id })?.nick ?? "user \(id)"
            let byText = by.flatMap { byID in room.users.first(where: { $0.id == byID })?.nick }.map { " by \($0)" } ?? ""
            let reasonText = reason.isEmpty ? "" : ": \(clean(reason))"
            rooms[chat]?.users.removeAll { $0.id == id }
            let subject = id == ownID ? "You were" : "\(name) was"
            info("\(subject) \(how)\(byText)\(reasonText).", to: buffer(.chat(chat)))
        default:
            return false
        }
        return true
    }

    /// Part of `receive`: returns false when the event is not one of its own.
    func receiveTalk(_ event: ServerEvent) -> Bool {
        switch event {
        case .topic(let chat, let nick, let text):
            guard rooms[chat] != nil else { return true }
            let topic = clean(text)
            // The first topic received after joining is the one in place, not a change.
            let changed = rooms[chat]?.topicSeen == true && rooms[chat]?.topic != topic
            rooms[chat]?.topicSeen = true
            rooms[chat]?.topic = topic
            rooms[chat]?.topicBy = clean(nick)
            if topic.isEmpty { return true }
            info(changed ? "\(clean(nick)) changed the topic to: \(topic)" : "Topic: \(topic) (set by \(clean(nick)))", to: buffer(.chat(chat)))
        case .say(let chat, let userID, let text, let files):
            guard rooms[chat] != nil else { return true }
            say(talkLines(text, files: files), in: chat, by: userID, text: text)
        case .action(let chat, let userID, let text, let files):
            guard rooms[chat] != nil else { return true }
            say([Line(.action, Attachment.joining(files, to: text))], in: chat, by: userID, text: text)
        case .privateMessage(let userID, let text, let files):
            let user = self.user(id: userID)
            let name = user?.nick ?? "user \(userID)"
            let target = buffer(.conversation(name))
            for line in talkLines(text, files: files) {
                var line = line
                line.nick = name
                line.tint = user?.tint ?? .plain
                emit(line, to: target)
            }
        case .broadcast(let userID, let text):
            let line = "Broadcast from \(nick(of: userID)): \(clean(text))"
            info(line, to: buffer(.server))
            if current.kind != .server { info(line) }
        default:
            return false
        }
        return true
    }

    /// Part of `receive`: returns false when the event is not one of its own.
    func receiveBoards(_ event: ServerEvent) -> Bool {
        switch event {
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
                lines.append(Line(.text, TextWidth.padLeft("\(index + 1)", to: 4) + "  " + board.name + rights,
                                  names: hasUnseenMention(inBoard: board.name)))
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
            // Written under the list, which would otherwise wipe it out.
            var missing: String?
            if let wanted = threadToOpen {
                threadToOpen = nil
                let shared = openingShared
                openingShared = false
                if let thread = threads.first(where: { $0.id.uppercased() == wanted.uppercased() }) {
                    openThread(thread)
                    return true
                }
                missing = shared ? "This post no longer exists." : "The thread that names you is not on this board any more."
                postToReveal = nil
            }
            var lines = [Line(.heading, "Board: \(board)")]
            if threads.isEmpty { lines.append(Line(.text, "  (no thread)")) }
            for (index, thread) in threads.enumerated() {
                let replies = thread.replies == 1 ? "1 reply" : "\(thread.replies) replies"
                lines.append(Line(.text, TextWidth.padLeft("\(index + 1)", to: 4) + "  " + thread.subject,
                                  names: mentions.contains { $0.isThread(thread.id) }))
                lines.append(Line(.text, "      by \(thread.nick), \(dateText(thread.date)), \(replies)"))
            }
            lines.append(Line(.text, ""))
            lines.append(Line(.text, "Type a number to read a thread; /post \(board) | subject | text starts one; /boards goes back."))
            page(buffer(.boards), lines)
            if let missing { fail(missing, to: buffer(.boards)) }
        case .thread(let id, let text, let files):
            guard currentThread?.id == id else { return true }
            pendingThreadText = text
            pendingThreadFiles = files
            pendingPosts = []
        case .post(let thread, let post):
            guard currentThread?.id == thread else { return true }
            pendingPosts.append(post)
        case .postListDone(let id):
            guard let thread = currentThread, thread.id == id else { return true }
            showThread(thread)
        case .threadAdded(let thread, let text, let isOwn):
            let thread = cleaned(thread)
            // Servers before beta 29 do not say the text: the subject may still name somebody.
            let named = !isOwn && markPost(in: thread.id, board: thread.board, by: thread.nick,
                                           text: thread.subject + "\n" + text, summary: thread)
            emit(Line(.info, "New thread in \(thread.board): \"\(thread.subject)\" by \(thread.nick).", names: named), to: buffer(.boards))
            if named { announcePost(subject: thread.subject, by: thread.nick, text: text) }
        case .threadChanged(let id, let board, let subject, _, let nick, let text, let isOwn):
            let isOpen = currentThread?.id == id && boardsPage == .thread(id)
            var named = false
            if let nick, !isOwn {
                named = markPost(in: id, board: board, by: nick, text: text,
                                 isOnScreen: isOpen && current.kind == .boards)
            }
            // After the line of the reply, as in the rooms.
            defer { if named { announcePost(subject: subject, by: nick ?? "", text: text) } }
            if isOpen, let thread = currentThread {
                if awaitingOwnReply {
                    awaitingOwnReply = false
                } else {
                    openThread(thread)
                    isReadingAgain = true
                }
                return true
            }
            guard let nick else { return true }
            emit(Line(.info, "New reply in \(clean(board)): \"\(clean(subject))\" by \(clean(nick)).", names: named), to: buffer(.boards))
        default:
            return false
        }
        return true
    }

    /// The page of a thread, once the server has given all of it.
    func showThread(_ thread: ThreadSummary) {
        let target = buffer(.boards)
        let isAgain = isReadingAgain && boardsPage == .thread(thread.id)
        isReadingAgain = false
        boardsPage = .thread(thread.id)
        var named: [Int] = []
        var revealed: Int?
        var number = 0
        // Each post has a number, for /chat and /link: the first is the thread.
        func heading(_ nick: String, _ date: Date?, _ text: String, id: String?) -> Line {
            let nick = clean(nick)
            number += 1
            var line = Line(.heading, "\(number)  \(nick), \(dateText(date))", names: postNamesUser(text, by: nick))
            if line.names {
                line.mention = newMentionID()
                named.append(lastMentionID)
            }
            if let id, let wanted = postToReveal, id.uppercased() == wanted.uppercased() {
                if line.mention == nil { line.mention = newMentionID() }
                revealed = line.mention
            }
            return line
        }

        var lines = [Line(.heading, thread.subject)]
        lines.append(Line(.text, "Board: \(thread.board)"))
        lines.append(Line(.text, ""))
        lines.append(heading(thread.nick, thread.date, thread.subject + "\n" + (pendingThreadText ?? ""), id: nil))
        lines.append(contentsOf: textLines(Attachment.joining(pendingThreadFiles, to: pendingThreadText ?? ""), indent: "  "))
        for post in pendingPosts {
            lines.append(Line(.text, ""))
            lines.append(heading(post.nick, post.date, post.text, id: post.id))
            lines.append(contentsOf: textLines(Attachment.joining(post.files, to: post.text), indent: "  "))
        }
        lines.append(Line(.text, ""))
        lines.append(Line(.text, "/reply <text> answers; /chat [number] talks about the thread or a post; /threads goes back to the list."))
        threadWriters = [thread.nick] + pendingPosts.map { clean($0.nick) }
        shownPosts = [nil] + pendingPosts.map { $0.id }
        postToReveal = nil
        pendingThreadText = nil
        pendingThreadFiles = []
        pendingPosts = []

        // Read again for a new reply, the page stays where it was; what named the user out of sight still does.
        let (scroll, unseen) = isAgain ? (target.scroll, unseenLines(in: target) + newMentionsInThread) : (0, 0)
        newMentionsInThread = 0
        page(target, lines)
        target.scroll = scroll
        for id in named.suffix(unseen) { remember(id, at: .line(target)) }
        if let wanted = threadToReveal, wanted.id == thread.id { target.reveal = named.suffix(wanted.count).first }
        if let revealed { target.reveal = revealed }
        threadToReveal = nil
        if current === target { mentions.removeAll { $0.isThread(thread.id) } }
    }

    private func unseenLines(in target: Buffer) -> Int {
        mentions.filter { $0.isLine(of: target) }.count
    }

    private func fileLine(_ number: Int, _ entry: FileEntry, name: String) -> Line {
        let size = entry.kind.isFolder
            ? (entry.itemCount == 1 ? "1 item" : "\(entry.itemCount) items")
            : Format.bytes(entry.size)
        return Line(.text, TextWidth.padLeft("\(number)", to: 4) + "  "
            + TextWidth.pad(entry.kind.label, to: 7, marker: false) + " "
            + TextWidth.padLeft(size, to: 10) + "  "
            + clean(name) + (entry.kind.isFolder ? "/" : ""))
    }

    private func showSearch(_ search: Search, limit: SearchLimit?) {
        pendingSearch = nil
        shownSearch = search
        entries = pendingEntries.sorted { $0.path.lowercased() < $1.path.lowercased() }
        pendingEntries = []
        var lines = [Line(.heading, "Search: " + search.text)]
        // Before the results: at the end of a thousand lines, nobody would read it.
        switch limit {
        case .reached:
            lines.append(Line(.error, "Incomplete: the server gives 1000 results at most. Say more, or search in a folder."))
        case .reachedElsewhere:
            lines.append(Line(.error, "Incomplete: this server searches everywhere and gives 1000 results at most. Some of this folder may be missing."))
        case nil:
            break
        }
        if entries.isEmpty { lines.append(Line(.text, "  (nothing found)")) }
        for (index, entry) in entries.enumerated() { lines.append(fileLine(index + 1, entry, name: entry.path)) }
        lines.append(Line(.text, ""))
        let count = entries.count == 1 ? "1 result. " : entries.isEmpty ? "" : "\(entries.count) results. "
        let hint = entries.isEmpty ? "" : "Type a number to open; /get <number> downloads; "
        lines.append(Line(.text, count + hint + "/files goes back to \(clean(directory))."))
        page(buffer(.files), lines)
    }

    /// Part of `receive`: returns false when the event is not one of its own.
    func receiveFiles(_ event: ServerEvent) -> Bool {
        switch event {
        case .fileList(let entry):
            pendingEntries.append(entry)
        case .fileListDone(let path, let available):
            hasListedFiles = true
            // Asked for before a search that came since: the search is what is wanted.
            guard pendingSearch == nil else { return true }
            shownSearch = nil
            directory = path.isEmpty ? "/" : path
            entries = pendingEntries.sorted { $0.name.lowercased() < $1.name.lowercased() }
            pendingEntries = []
            var lines = [Line(.heading, "Files: \(clean(directory))")]
            if entries.isEmpty { lines.append(Line(.text, "  (empty)")) }
            for (index, entry) in entries.enumerated() { lines.append(fileLine(index + 1, entry, name: entry.name)) }
            lines.append(Line(.text, ""))
            let room = available >= 1024 ? "\(Format.bytes(available)) available. " : ""
            lines.append(Line(.text, "\(room)Type a number to open; /get <number> downloads; /cd .. goes up; /put <local file> uploads here."))
            let pointed = revealFile(in: &lines)
            page(buffer(.files), lines)
            if let pointed { info(pointed, to: buffer(.files)) }
        case .fileFound(let number, let entry):
            if number == lastSearch, pendingSearch != nil { pendingEntries.append(entry) }
        case .searchDone(let number, let limit):
            guard number == lastSearch, let search = pendingSearch else { return true }
            showSearch(search, limit: limit)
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
        case .sharedResolved(let number, let detail):
            receiveShared(number, detail)
        default:
            return false
        }
        return true
    }
}
