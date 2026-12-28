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

    struct Room {
        var users: [User] = []
        var topic = ""
        var topicBy = ""
        var listed = false
        var topicSeen = false
    }

    enum BoardsPage: Equatable {
        case none
        case boards
        case threads(String)
        case thread(String)
    }

    // MARK: State

    public internal(set) var buffers: [Buffer] = []
    public internal(set) var currentIndex = 0
    public internal(set) var link: Link = .idle
    public internal(set) var server = ServerSummary()
    public internal(set) var address = ""
    public internal(set) var ownID: UInt32 = 0
    public internal(set) var ownNick = ""
    public internal(set) var chatNames: [(id: UInt32, name: String)] = []
    var rooms: [UInt32: Room] = [:]
    /// Rooms to be in: joined again after a reconnection.
    public internal(set) var wantedChats: [UInt32] = [1]

    public internal(set) var boards: [Board] = []
    var pendingBoards: [Board] = []
    public internal(set) var threads: [ThreadSummary] = []
    var pendingThreads: [ThreadSummary] = []
    var boardsPage: BoardsPage = .none
    var requestedBoard: String?
    public internal(set) var currentThread: ThreadSummary?
    var pendingThreadText: String?
    var pendingThreadFiles: [String] = []
    var pendingPosts: [Post] = []
    var awaitingOwnReply = false

    public internal(set) var directory = "/"
    public internal(set) var entries: [FileEntry] = []
    var pendingEntries: [FileEntry] = []

    var hasListedFiles = false

    struct Search: Equatable {
        var query: String
        var folder: String?

        var text: String { "\"\(query)\"" + (folder.map { " in \($0) and its subfolders" } ?? " on the whole server") }
    }
    /// What the files view shows the result of; nil for a folder.
    var shownSearch: Search?
    /// The one the server is answering. An older one has no say any more.
    var pendingSearch: Search?
    var lastSearch = 0

    /// When true, the boards and the files are listed when their view is first shown. Batch mode leaves
    /// it false: a script gets what it asks for.
    public var loadsPages = false
    var hasAskedForBoards = false
    var hasAskedForFiles = false

    public internal(set) var transfers: [TransferProgress] = []

    /// The rule of nicknames, shared by all the clients.
    public var nickRule = NickRule.none
    /// What names the user and was not seen yet, the oldest first.
    var mentions: [Mention] = []
    var lastMentionID = 0
    /// A thread to open once the list of its board is there, for a mention.
    var threadToOpen: String?
    /// How many of the last posts that name the user were not seen, in a thread being opened for them.
    var threadToReveal: (id: String, count: Int)?
    /// The same in the thread on screen, which is being read again.
    var newMentionsInThread = 0
    var isReadingAgain = false
    /// Who wrote in the thread shown, in the order of the posts.
    var threadWriters: [String] = []
    /// The uuids of the posts of the thread shown, by their number on the page; the first is the thread.
    var shownPosts: [String?] = []

    /// The shared rule of links, the same for all the clients.
    public var linkRule = LinkRule.none
    /// "host" or "host:port" (when not 4871): the server named in a link given outside Wired.
    public var linkServer: String?
    /// What was shared in the chats and conversations, by number.
    var sharedItems: [SharedItem] = []
    /// The chat or conversation shown last: where /chat says things when the view shown is another.
    var lastTalk: Buffer.Kind?
    /// A post to bring on screen once its thread is shown, and a file once its folder is listed.
    var postToReveal: String?
    var fileToReveal: String?
    /// The thread to open is one that was shared, not one that names the user.
    var openingShared = false

    // MARK: Outputs

    /// Something to send or to do.
    public var onRequest: ((Request) -> Void)?
    /// A line was added to a view (batch mode prints it).
    public var onLine: ((Buffer, Line) -> Void)?
    /// Something names the user: the view, who wrote it, the text on one line.
    public var onMention: ((Buffer, String, String) -> Void)?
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

    func buffer(_ kind: Buffer.Kind) -> Buffer {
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

    func insert(_ buffer: Buffer, at index: Int) {
        let shown = buffers.isEmpty ? nil : current
        buffers.insert(buffer, at: index)
        if let shown, let position = buffers.firstIndex(where: { $0 === shown }) { currentIndex = position }
    }

    func remove(_ target: Buffer) {
        guard let index = buffers.firstIndex(where: { $0 === target }) else { return }
        mentions.removeAll { $0.isLine(of: target) }
        let shown = current
        buffers.remove(at: index)
        if shown === target {
            currentIndex = max(0, min(index - 1, buffers.count - 1))
            current.unread = 0
        } else if let position = buffers.firstIndex(where: { $0 === shown }) {
            currentIndex = position
        }
    }

    /// Goes to a view, by its place in the list.
    public func show(index: Int) {
        guard index >= 0, index < buffers.count else { return }
        select(index)
        loadPageIfNeeded()
    }

    /// Goes to a view for a command that says itself what must be loaded in it.
    func show(_ target: Buffer) {
        if let index = buffers.firstIndex(where: { $0 === target }) { select(index) }
    }

    private func select(_ index: Int) {
        currentIndex = index
        current.unread = 0
        switch current.kind {
        case .chat, .conversation: lastTalk = current.kind
        default: break
        }
        // The thread left open is on screen again.
        if current.kind == .boards, case .thread(let id) = boardsPage { mentions.removeAll { $0.isThread(id) } }
        onChange?()
    }

    /// The boards and the files are listed the first time they are seen, once per connection when the server refuses.
    func loadPageIfNeeded() {
        guard loadsPages, isOnline else { return }
        switch current.kind {
        case .boards where boardsPage == .none && !hasAskedForBoards:
            run(.boards)
        case .files where !hasListedFiles && !hasAskedForFiles:
            run(.files(nil))
        default:
            break
        }
    }

    public func showNext() { show(index: (currentIndex + 1) % buffers.count) }
    public func showPrevious() { show(index: (currentIndex + buffers.count - 1) % buffers.count) }

    func emit(_ line: Line, to target: Buffer) {
        var line = line
        // Every line goes through here, whoever its words come from: none of them drives the terminal.
        line.text = clean(line.text)
        line.nick = line.nick.map(clean)
        if line.time == nil, line.kind != .text, line.kind != .heading { line.time = clock() }
        target.append(line)
        if target.lines.count >= Buffer.lineLimit { forgetLostMentions(in: target) }
        // The second row of something shared is not another message.
        if target !== current, line.kind == .say || line.kind == .action, line.shared?.row != 1 { target.unread += 1 }
        onLine?(target, line)
        onChange?()
    }

    func info(_ text: String, to target: Buffer? = nil) {
        emit(Line(.info, text), to: target ?? current)
    }

    func fail(_ text: String, to target: Buffer? = nil) {
        emit(Line(.error, text), to: target ?? current)
    }

    /// Empties a page and writes its new content; multi-line texts are split.
    func page(_ target: Buffer, _ lines: [Line]) {
        target.removeAllLines()
        forgetLostMentions(in: target)
        target.fromTop = true
        for line in lines { emit(line, to: target) }
        onChange?()
    }

    func textLines(_ text: String, kind: Line.Kind = .text, indent: String = "") -> [Line] {
        TextWidth.sanitize(text, keepNewlines: true)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { Line(kind, indent + String($0), hang: kind == .text ? indent.count : 0) }
    }

    func send(_ request: Request) {
        onRequest?(request)
    }

    // MARK: Names

    public func chatName(_ id: UInt32) -> String {
        chatNames.first(where: { $0.id == id })?.name ?? (id == 1 ? "Public Chat" : "Chat \(id)")
    }

    /// In the order they arrived, as the server lists them.
    public func users(inChat id: UInt32) -> [User] { rooms[id]?.users ?? [] }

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

    func nick(of id: UInt32) -> String {
        user(id: id)?.nick ?? "user \(id)"
    }

    /// Files and folders of the folder shown whose name begins with `prefix`. Only what was
    /// already listed is offered: Tab asks nothing to the server.
    public func fileCompletions(for prefix: String) -> [PathCandidate] {
        // What a search finds lies in many folders: a name alone would not lead to it.
        guard shownSearch == nil else { return [] }
        let lowered = prefix.lowercased()
        return entries
            .map { PathCandidate(name: Format.lastComponent($0.path), isFolder: $0.kind.isFolder) }
            .filter { $0.name.lowercased().hasPrefix(lowered) }
    }

    func currentChat() -> UInt32? {
        if case .chat(let id) = current.kind { return id }
        return nil
    }

    func chatID(for argument: String) -> UInt32? {
        if let number = UInt32(argument), chatNames.contains(where: { $0.id == number }) || number == 1 { return number }
        let lowered = argument.lowercased()
        if let exact = chatNames.first(where: { $0.name.lowercased() == lowered }) { return exact.id }
        let starting = chatNames.filter { $0.name.lowercased().hasPrefix(lowered) }
        return starting.count == 1 ? starting[0].id : nil
    }

    var isOnline: Bool { link == .online }

    /// True once connected and in every room asked for: commands can be given.
    public var isSettled: Bool {
        isOnline && wantedChats.allSatisfy { rooms[$0]?.listed == true }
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

    // MARK: Dates

    public var timeZone = TimeZone.current

    func components(_ date: Date) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    }

    func two(_ value: Int?) -> String {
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
            if let shownSearch { return "\(name) | search: \(clean(shownSearch.text))" }
            return "\(name) | files: \(clean(directory))"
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

    /// The views as shown in the status line: `[1:server] 2:#Public Chat(5,@1) 3:@Ana(2)`. After `@`, how
    /// many messages name the user and were not seen.
    public var tabsText: String {
        var parts: [String] = []
        for (index, buffer) in buffers.enumerated() {
            var text = "\(index + 1):\(buffer.tabName)"
            let named = unseenMentions(in: buffer)
            let counts = [buffer.unread > 0 ? "\(buffer.unread)" : "", named > 0 ? "@\(named)" : ""].filter { !$0.isEmpty }
            if !counts.isEmpty { text += "(" + counts.joined(separator: ",") + ")" }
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

    /// Mentions not seen yet, all views together.
    public var unseenMentionCount: Int { mentions.count }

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
