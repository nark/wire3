// What names the user, in the rooms and on the boards: marked, kept until seen, gone to one after the other.

import Foundation

/// Something that names the user and has not been seen yet.
struct Mention {
    enum Place {
        /// A line of a view, the one whose `mention` is `id`.
        case line(Buffer)
        /// A thread that is not on screen. `summary` when the server has said enough to open it.
        case thread(id: String, board: String, summary: ThreadSummary?)
    }

    let id: Int
    let place: Place

    func isLine(of buffer: Buffer) -> Bool {
        if case .line(let own) = place { return own === buffer }
        return false
    }

    func isThread(_ id: String) -> Bool {
        if case .thread(let own, _, _) = place { return own == id }
        return false
    }
}

extension Engine {
    static let mentionLimit = 1000

    /// True when `text`, written by `sender`, names the user.
    func namesUser(_ text: String, by sender: String, inChat chat: UInt32 = 1) -> Bool {
        guard !ownNick.isEmpty,
              // The same person from another device.
              sender.compare(ownNick, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame,
              nickRule.names(ownNick, text, []) else { return false }
        // Only now is it worth asking whether it belongs to a longer nickname, "Jean Paul" for "Jean".
        return nickRule.names(ownNick, text, users(inChat: chat).map { $0.nick })
    }

    /// The same on the boards, where the reply to a post that names somebody does not name them again by quoting it.
    func postNamesUser(_ text: String, by sender: String) -> Bool {
        guard text.contains(">") else { return namesUser(text, by: sender) }
        let own = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }
        return namesUser(own.joined(separator: "\n"), by: sender)
    }

    func newMentionID() -> Int {
        lastMentionID += 1
        return lastMentionID
    }

    func remember(_ id: Int, at place: Mention.Place) {
        mentions.append(Mention(id: id, place: place))
        if mentions.count > Engine.mentionLimit { mentions.removeFirst(mentions.count - Engine.mentionLimit) }
        onChange?()
    }

    /// Something said in a room: `lines` are given, with the mark of a mention if it is one.
    func say(_ lines: [Line], in chat: UInt32, by userID: UInt32, text: String) {
        let user = self.user(id: userID)
        let nick = user?.nick ?? "user \(userID)"
        let id = userID != ownID && namesUser(text, by: nick, inChat: chat) ? newMentionID() : nil
        let target = buffer(.chat(chat))
        for line in lines {
            var line = line
            line.nick = nick
            line.tint = user?.tint ?? .plain
            line.own = userID == ownID
            line.names = id != nil
            line.mention = id
            emit(line, to: target)
        }
        guard let id else { return }
        remember(id, at: .line(target))
        onMention?(target, nick, clean(text))
    }

    /// Something of somebody else on the boards. Returns true, and remembers it, when it names the user.
    func markPost(in thread: String, board: String, by nick: String, text: String,
                    summary: ThreadSummary? = nil, isOnScreen: Bool = false) -> Bool {
        guard postNamesUser(text, by: nick) else { return false }
        // On screen the thread is read again, and its new post is then a line that names the user.
        if isOnScreen { newMentionsInThread += 1 } else { remember(newMentionID(), at: .thread(id: thread, board: board, summary: summary)) }
        return true
    }

    func announcePost(subject: String, by nick: String, text: String) {
        onMention?(buffer(.boards), clean(nick), clean("\(subject) | \(text)"))
    }

    /// The mentions that were on screen are seen. Returns true when one of them was still counted.
    @discardableResult
    public func see(mentions ids: Set<Int>) -> Bool {
        guard !ids.isEmpty, mentions.contains(where: { ids.contains($0.id) }) else { return false }
        mentions.removeAll { ids.contains($0.id) }
        return true
    }

    /// How many mentions have not been seen in a view.
    func unseenMentions(in buffer: Buffer) -> Int {
        mentions.reduce(0) { total, mention in
            if case .thread = mention.place { return total + (buffer.kind == .boards ? 1 : 0) }
            return total + (mention.isLine(of: buffer) ? 1 : 0)
        }
    }

    func hasUnseenMention(inBoard board: String) -> Bool {
        mentions.contains { if case .thread(_, board, _) = $0.place { return true } else { return false } }
    }

    /// The lines of a view are gone, or some of them: so are the mentions they held.
    func forgetLostMentions(in buffer: Buffer) {
        guard mentions.contains(where: { $0.isLine(of: buffer) }) else { return }
        let left = Set(buffer.lines.compactMap { $0.mention })
        mentions.removeAll { $0.isLine(of: buffer) && !left.contains($0.id) }
    }

    /// Shows the oldest mention not seen yet.
    public func showNextMention() {
        while let next = mentions.first {
            switch next.place {
            case .line(let target):
                mentions.removeFirst()
                guard buffers.contains(where: { $0 === target }), target.lines.contains(where: { $0.mention == next.id }) else { continue }
                show(target)
                target.reveal = next.id
                return
            case .thread(let id, let board, let summary):
                guard requireOnline() else { return }
                let count = mentions.filter { $0.isThread(id) }.count
                mentions.removeAll { $0.isThread(id) }
                show(buffer(.boards))
                requestedBoard = board
                threadToReveal = (id, count)
                if let thread = threads.first(where: { $0.id == id }) ?? summary {
                    openThread(thread)
                } else {
                    // A reply says too little of its thread to show it.
                    threadToOpen = id
                    pendingThreads = []
                    send(.getThreads(board: board))
                }
                return
            }
        }
        info("Nothing names you that you have not seen.")
    }

    /// Those whose nickname can complete what is typed: in the order they came, without the user. On the
    /// boards, those who write in the thread come first, the last one before the others.
    public var nicksToComplete: [String] {
        var people: [User] = []
        var writers: [String] = []
        if case .chat(let id) = current.kind {
            people = users(inChat: id)
        } else {
            for id in rooms.keys.sorted() { people += users(inChat: id) }
            if current.kind == .boards, case .thread = boardsPage { writers = threadWriters.reversed() }
        }
        var seen = Set<String>()
        return (writers + people.filter { $0.id != ownID }.map { $0.nick })
            .filter { !$0.isEmpty && $0 != ownNick && seen.insert($0).inserted }
    }

    public func nickCompletion(text: String, cursor: Int) -> NickCompletion? {
        nickRule.completion(text, cursor, nicksToComplete)
    }
}
