// The network side: one connection to a Wired server, kept alive, translated both ways
// between protocol messages and what the engine understands.

import Foundation
import WireCore
import WiredSwift

/// Who to connect as, once the command line, the bookmark and the prompts are resolved.
struct Account {
    var host: String
    var port: Int
    var login: String
    var password: String
    var nick: String
    var status: String
    /// Nil shows the default picture.
    var icon: Data?

    var display: String { Target(host: host, port: port, login: login).display }

    var url: Url {
        let hostPart = host.contains(":") ? "[\(host)]" : host
        let credentials = password.isEmpty ? Target.encode(login) : "\(Target.encode(login)):\(Target.encode(password))"
        return Url(withString: "wired://\(credentials)@\(hostPart):\(port)")
    }
}

final class Session: NSObject, ConnectionDelegate, ClientInfoDelegate {
    private let spec: P7Spec
    private(set) var account: Account
    private let trust: KnownServerIdentities
    /// Events for the engine, always given on the main queue.
    private let deliver: (ServerEvent) -> Void
    private let debug: Bool

    private var connection: Connection?
    private var running = false
    private var backoff = Backoff()
    private var retryPending = false
    private var everConnected = false
    /// Why the server must not be tried again, when it must not.
    private var refusal: [String]?
    private let refusalLock = NSLock()
    private var loginError: String?
    /// Requests wire makes on its own at login: a refusal of one of them is not the user's concern.
    private var quietTransactions: Set<UInt32> = []
    private struct FileQuery {
        let transaction: UInt32
        let number: Int
        let query: String
        let folder: String?
        var received = 0
        var kept = 0
    }
    /// The search being answered, known by the transaction of its request. The answer of an older one is left out.
    private var search: FileQuery?
    private(set) lazy var transfers = TransferManager(session: self)

    /// Called on the main queue when the connection is given up for good.
    var onGiveUp: (() -> Void)?
    /// Questions about shared things, by transaction, with what their answers have said so far.
    private enum Resolution {
        case threads(number: Int, board: String, thread: String, post: String?, found: ThreadSummary?)
        case posts(number: Int, subject: String, post: String, found: Post?)
        case info(number: Int, path: String)
        case listing(number: Int, path: String, found: FileEntry?)
    }
    private var resolutions: [UInt32: Resolution] = [:]
    private(set) var isOnline = false

    init(spec: P7Spec, account: Account, trust: KnownServerIdentities, debug: Bool, deliver: @escaping (ServerEvent) -> Void) {
        self.spec = spec
        self.account = account
        self.trust = trust
        self.debug = debug
        self.deliver = deliver
    }

    // MARK: Connecting

    func start() {
        running = true
        connect()
    }

    func stop() {
        running = false
        isOnline = false
        let old = connection
        connection = nil
        if let old {
            old.removeDelegate(self)
            if old.isConnected() { old.disconnect() }
        }
    }

    /// Drops the link and connects again at once.
    func reconnectNow() {
        guard running else {
            start()
            return
        }
        backoff.reset()
        let old = connection
        connection = nil
        isOnline = false
        if let old {
            old.removeDelegate(self)
            if old.isConnected() { old.disconnect() }
        }
        deliver(.connectionLost("reconnecting on request"))
        connect()
    }

    /// A connection set up like the main one: same identity checks, same account.
    func makeConnection(interactive: Bool) -> Connection {
        let created = Connection(withSpec: spec)
        created.interactive = interactive
        created.clientInfoDelegate = self
        created.nick = account.nick
        created.status = account.status
        if let icon = account.icon { created.icon = icon.base64EncodedString() }
        installTrustHandlers(on: created)
        return created
    }

    private func installTrustHandlers(on connection: Connection) {
        let host = account.host
        let port = account.port
        let file = trust.fileURL.path
        let handlers = trust.handlers(host: host, port: port) { [weak self] event in
            switch event {
            case .recorded(.classical, let fingerprint), .updated(.classical, let fingerprint):
                self?.notice("First connection to \(host):\(port): its identity was recorded (\(fingerprint)).")
            case .recorded(.postQuantum, let fingerprint), .updated(.postQuantum, let fingerprint):
                self?.notice("The post-quantum identity of \(host):\(port) was recorded (\(fingerprint)).")
            case .withoutIdentity:
                self?.notice("\(host):\(port) does not prove its identity (older server): nothing can be remembered.")
            case .refused(let kind, let shown, let recorded):
                self?.refuse(ServerRefusal.explanation(host: host, port: port, shown: shown, recorded: recorded,
                                                       postQuantum: kind == .postQuantum, file: file))
            case .unreadable:
                self?.refuse(["\(file) cannot be read: the identity of \(host):\(port) cannot be checked. Fix or remove the file."])
            case .notSaved(let reason):
                self?.notice("The identity of \(host):\(port) could not be saved in \(file): \(reason) "
                    + "It is accepted for now, and will not be recognised next time.")
            }
        }
        connection.serverTrustHandler = handlers.identity
        connection.postQuantumTrustHandler = handlers.postQuantum
    }

    private func notice(_ text: String) {
        DispatchQueue.main.async { self.deliver(.notice(text)) }
    }

    private func refuse(_ lines: [String]) {
        refusalLock.lock()
        if refusal == nil { refusal = lines }
        refusalLock.unlock()
    }

    private func takeRefusal() -> [String]? {
        refusalLock.lock()
        defer { refusalLock.unlock() }
        return refusal
    }

    private func connect() {
        let created = makeConnection(interactive: true)
        created.addDelegate(self)
        connection = created
        loginError = nil
        let url = account.url
        deliver(.connecting(account.display))

        DispatchQueue.global().async { [weak self] in
            do {
                try created.connect(withUrl: url)
            } catch {
                DispatchQueue.main.async { self?.connectFailed(created, error: error) }
            }
        }
    }

    private func connectFailed(_ failed: Connection, error: Error) {
        guard running, failed === connection else { return }
        if debug { FileHandle.standardError.write(Data("debug: connect failed: \(String(reflecting: error))\n".utf8)) }
        isOnline = false
        failed.removeDelegate(self)
        if failed.isConnected() { failed.disconnect() }

        if let lines = takeRefusal() {
            giveUp(lines)
            return
        }
        if let loginError {
            giveUp(["The server refused the login \"\(account.login)\": \(loginError).",
                    "Check the login and the password."])
            return
        }
        // A server that does not accept the password closes the connection during the key
        // exchange, without a word: seen from here, a connection reset. On a first connection
        // that is taken for a refusal; trying again and again would only get the address banned.
        if !everConnected, let network = error as? NetworkError, network == .connectionReset || network == .brokenPipe {
            giveUp(["\(account.host):\(account.port) closed the connection while the login \"\(account.login)\" was being checked.",
                    "This is what a wrong login or password looks like. Check them and try again."])
            return
        }
        deliver(.connectFailed(Session.describe(error)))
        scheduleRetry()
    }

    private func giveUp(_ lines: [String]) {
        running = false
        connection = nil
        deliver(.connectionRefused(lines))
        onGiveUp?()
    }

    private func scheduleRetry() {
        guard running, !retryPending else { return }
        retryPending = true
        let delay = backoff.next()
        deliver(.reconnecting(seconds: delay, attempt: backoff.attempt))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.retryPending = false
            guard self.running, !self.isOnline else { return }
            self.connect()
        }
    }

    static func describe(_ error: Error) -> String {
        if let wired = error as? WiredError { return wired.message }
        if let localized = error as? LocalizedError, let text = localized.errorDescription { return text }
        return "\(error)"
    }

    // MARK: ClientInfoDelegate

    func clientInfoApplicationName(for connection: Connection) -> String? { "wire" }
    func clientInfoApplicationVersion(for connection: Connection) -> String? { WireVersion.string }
    func clientInfoApplicationBuild(for connection: Connection) -> String? { WireVersion.build }

    // MARK: ConnectionDelegate

    func connectionDidLogin(connection: Connection, message: P7Message) {
        guard connection === self.connection else { return }
        // The library also reports a refused login here: the message is then the refusal.
        guard message.name == "wired.login" else {
            if message.name == "wired.banned" {
                loginError = "this address is banned"
            } else {
                let name = spec.error(forMessage: message)?.name ?? "wired.error"
                loginError = name.replacingOccurrences(of: "wired.error.", with: "").replacingOccurrences(of: "_", with: " ")
            }
            return
        }
        isOnline = true
        everConnected = true
        quietTransactions.removeAll()
        resolutions.removeAll()
        search = nil
        backoff.reset()
        var summary = Session.summary(connection.serverInfo)
        summary.keyExchange = connection.usesPostQuantumKeyExchange
            ? "hybrid, classical and post-quantum (P-521 + ML-KEM-768)"
            : "classical (P-521)"
        if let socket = connection.socket { summary.cipher = socket.cipherType.description }
        deliver(.connected(summary, userID: connection.userID ?? 0, nick: connection.nick))
    }

    func connectionDisconnected(connection: Connection, error: Error?) {
        guard running, connection === self.connection, isOnline else { return }
        isOnline = false
        connection.removeDelegate(self)
        deliver(.connectionLost(error.map(Session.describe) ?? "the server closed the connection or stopped answering"))
        scheduleRetry()
    }

    func connectionDidReceiveError(connection: Connection, message: P7Message) {
        guard connection === self.connection else { return }
        if debug { Session.dump(message) }
        if let transaction = message.uint32(forField: "wired.transaction"), quietTransactions.remove(transaction) != nil { return }
        let name = spec.error(forMessage: message)?.name ?? "wired.error"
        if let transaction = message.uint32(forField: "wired.transaction"), let resolution = resolutions.removeValue(forKey: transaction) {
            resolutionFailed(resolution, error: name)
            return
        }
        deliver(.error(name: name, text: message.string(forField: "wired.error.string") ?? ""))
    }

    func connectionDidReceiveMessage(connection: Connection, message: P7Message) {
        guard connection === self.connection else { return }
        if debug { Session.dump(message) }
        if let transaction = message.uint32(forField: "wired.transaction"), resolutions[transaction] != nil {
            resolve(message, transaction: transaction)
            return
        }
        for event in translate(message) { deliver(event) }
    }

    private static func dump(_ message: P7Message) {
        let keys = message.parameterKeys.sorted().joined(separator: " ")
        FileHandle.standardError.write(Data("debug: \(message.name ?? "?") { \(keys) }\n".utf8))
    }

    static func summary(_ info: ServerInfo?) -> ServerSummary {
        guard let info else { return ServerSummary() }
        return ServerSummary(name: TextWidth.sanitize(info.serverName),
                             description: TextWidth.sanitize(info.serverDescription),
                             version: TextWidth.sanitize("\(info.applicationName) \(info.applicationVersion) (\(info.applicationBuild))"),
                             host: TextWidth.sanitize("\(info.osName) \(info.osVersion) (\(info.arch))"),
                             startTime: info.startTime,
                             filesCount: info.filesCount,
                             filesSize: info.filesSize)
    }

    // MARK: Messages from the server

    private func user(from message: P7Message) -> User? {
        guard let id = message.uint32(forField: "wired.user.id") else { return nil }
        return User(id: id,
                    nick: message.string(forField: "wired.user.nick") ?? "user \(id)",
                    status: message.string(forField: "wired.user.status") ?? "",
                    idle: message.bool(forField: "wired.user.idle") ?? false,
                    color: message.enumeration(forField: "wired.account.color") ?? 0)
    }

    private func thread(from message: P7Message) -> ThreadSummary? {
        guard let id = message.uuid(forField: "wired.board.thread") else { return nil }
        return ThreadSummary(id: id,
                             board: message.string(forField: "wired.board.board") ?? "",
                             subject: message.string(forField: "wired.board.subject") ?? "",
                             nick: message.string(forField: "wired.user.nick") ?? "",
                             replies: message.uint32(forField: "wired.board.replies") ?? 0,
                             date: message.date(forField: "wired.board.post_date"),
                             latestReplyDate: message.date(forField: "wired.board.latest_reply_date"))
    }

    private func translate(_ message: P7Message) -> [ServerEvent] {
        translateChat(message) ?? translateBoards(message) ?? translateFiles(message) ?? []
    }

    private func translateChat(_ message: P7Message) -> [ServerEvent]? {
        let chat = message.uint32(forField: "wired.chat.id") ?? 0
        switch message.name ?? "" {
        case "wired.chat.chat_list":
            return [.chatList(id: chat, name: message.string(forField: "wired.chat.name") ?? "Chat \(chat)")]
        case "wired.chat.chat_list.done":
            return [.chatListDone]
        case "wired.chat.public_chat_created":
            return [.chatCreated(id: chat, name: message.string(forField: "wired.chat.name") ?? "Chat \(chat)")]
        case "wired.chat.public_chat_deleted":
            return [.chatDeleted(id: chat)]
        case "wired.chat.user_list":
            return user(from: message).map { [.userList(chat: chat, $0)] } ?? []
        case "wired.chat.user_list.done":
            return [.userListDone(chat: chat)]
        case "wired.chat.user_join":
            return user(from: message).map { [.userJoin(chat: chat, $0)] } ?? []
        case "wired.chat.user_leave":
            return message.uint32(forField: "wired.user.id").map { [.userLeave(chat: chat, id: $0)] } ?? []
        case "wired.chat.user_status", "wired.chat.user_icon":
            // An icon change carries no nick: only a full status report updates the user.
            guard message.string(forField: "wired.user.nick") != nil else { return [] }
            return user(from: message).map { [.userStatus(chat: chat, $0)] } ?? []
        case "wired.chat.user_kick", "wired.chat.user_ban", "wired.chat.user_disconnect":
            guard let id = message.uint32(forField: "wired.user.disconnected_id") else { return [] }
            let how = message.name == "wired.chat.user_kick" ? "kicked" : message.name == "wired.chat.user_ban" ? "banned" : "disconnected"
            return [.userRemoved(chat: chat, id: id, by: message.uint32(forField: "wired.user.id"),
                                 reason: message.string(forField: "wired.user.disconnect_message") ?? "", how: how)]
        case "wired.chat.topic":
            return [.topic(chat: chat, nick: message.string(forField: "wired.user.nick") ?? "",
                           text: message.string(forField: "wired.chat.topic.topic") ?? "")]
        case "wired.chat.say":
            return [.say(chat: chat, userID: message.uint32(forField: "wired.user.id") ?? 0,
                         text: message.string(forField: "wired.chat.say") ?? "", files: Session.attachments(message))]
        case "wired.chat.me":
            return [.action(chat: chat, userID: message.uint32(forField: "wired.user.id") ?? 0,
                            text: message.string(forField: "wired.chat.me") ?? "", files: Session.attachments(message))]
        case "wired.message.message":
            return [.privateMessage(userID: message.uint32(forField: "wired.user.id") ?? 0,
                                    text: message.string(forField: "wired.message.message") ?? "", files: Session.attachments(message))]
        case "wired.message.broadcast":
            return [.broadcast(userID: message.uint32(forField: "wired.user.id") ?? 0,
                               text: message.string(forField: "wired.message.broadcast") ?? "")]
        default:
            return nil
        }
    }

    private func translateBoards(_ message: P7Message) -> [ServerEvent]? {
        switch message.name ?? "" {
        case "wired.board.board_list":
            guard let name = message.string(forField: "wired.board.board") else { return [] }
            return [.boardList(Board(name: name,
                                     readable: message.bool(forField: "wired.board.readable") ?? true,
                                     writable: message.bool(forField: "wired.board.writable") ?? true))]
        case "wired.board.board_list.done":
            return [.boardListDone]
        case "wired.board.thread_list":
            return thread(from: message).map { [.threadList($0)] } ?? []
        case "wired.board.thread_list.done":
            return [.threadListDone]
        case "wired.board.thread":
            guard let id = message.uuid(forField: "wired.board.thread") else { return [] }
            return [.thread(id: id, text: message.string(forField: "wired.board.text") ?? "", files: Session.attachments(message))]
        case "wired.board.post_list":
            guard let id = message.uuid(forField: "wired.board.thread") else { return [] }
            return [.post(thread: id, Post(id: message.uuid(forField: "wired.board.post"),
                                           nick: message.string(forField: "wired.user.nick") ?? "",
                                           date: message.date(forField: "wired.board.post_date"),
                                           text: message.string(forField: "wired.board.text") ?? "",
                                           files: Session.attachments(message)))]
        case "wired.board.post_list.done":
            guard let id = message.uuid(forField: "wired.board.thread") else { return [] }
            return [.postListDone(thread: id)]
        case "wired.board.thread_added":
            return thread(from: message).map {
                [.threadAdded($0, text: message.string(forField: "wired.board.text") ?? "",
                              isOwn: message.bool(forField: "wired.board.own_thread") ?? false)]
            } ?? []
        case "wired.board.thread_changed":
            guard let id = message.uuid(forField: "wired.board.thread") else { return [] }
            // Only a change that carries a post is a new reply.
            let isReply = message.string(forField: "wired.board.post") != nil || message.uuid(forField: "wired.board.post") != nil
            return [.threadChanged(thread: id,
                                   board: message.string(forField: "wired.board.board") ?? "",
                                   subject: message.string(forField: "wired.board.subject") ?? "",
                                   replies: message.uint32(forField: "wired.board.replies") ?? 0,
                                   nick: isReply ? message.string(forField: "wired.user.nick") : nil,
                                   text: isReply ? message.string(forField: "wired.board.text") ?? "" : "",
                                   isOwn: message.bool(forField: "wired.board.own_post") ?? false)]
        default:
            return nil
        }
    }

    private func translateFiles(_ message: P7Message) -> [ServerEvent]? {
        switch message.name ?? "" {
        case "wired.server_info":
            var summary = Session.summary(connection?.serverInfo)
            summary.keyExchange = ""
            return [.serverInfo(summary)]

        case "wired.file.file_list":
            guard let path = message.string(forField: "wired.file.path") else { return [] }
            return [.fileList(fileEntry(message, path: path))]
        case "wired.file.file_list.done":
            return [.fileListDone(path: message.string(forField: "wired.file.path") ?? "/",
                                  available: message.uint64(forField: "wired.file.available") ?? 0)]
        case "wired.file.search_list":
            guard let current = search, message.uint32(forField: "wired.transaction") == current.transaction,
                  let path = message.string(forField: "wired.file.path") else { return [] }
            search?.received += 1
            // A server before beta 29 does not know of folders, and searches everywhere.
            guard FileSearch.keeps(path, query: current.query, in: current.folder) else { return [] }
            search?.kept += 1
            return [.fileFound(search: current.number, fileEntry(message, path: path))]
        case "wired.file.search_list.done":
            guard let done = search, message.uint32(forField: "wired.transaction") == done.transaction else { return [] }
            search = nil
            let limit: SearchLimit? = done.received < FileSearch.maximumResults ? nil : done.received == done.kept ? .reached : .reachedElsewhere
            return [.searchDone(search: done.number, limit: limit)]
        case "wired.file.info":
            return [.fileInfo(fileDetails(message))]
        case "wired.user.info":
            return [.userInfo(userDetails(message))]
        default:
            return nil
        }
    }

    private func fileEntry(_ message: P7Message, path: String) -> FileEntry {
        FileEntry(path: path,
                  kind: Session.fileKind(message.enumeration(forField: "wired.file.type")),
                  size: message.uint64(forField: "wired.file.data_size") ?? 0,
                  itemCount: message.uint32(forField: "wired.file.directory_count") ?? 0,
                  modified: message.date(forField: "wired.file.modification_time"))
    }

    /// The names of the files attached to a message.
    private static func attachments(_ message: P7Message) -> [String] {
        struct Descriptor: Decodable { let name: String }
        return (message.stringList(forField: "wired.attachment.descriptors") ?? [])
            .compactMap { try? JSONDecoder().decode(Descriptor.self, from: Data($0.utf8)).name }
    }

    private static func fileKind(_ value: UInt32?) -> FileEntry.Kind {
        switch value ?? 0 {
        case 1: return .directory
        case 2: return .uploads
        case 3: return .dropBox
        case 4: return .sync
        default: return .file
        }
    }

    private func dateText(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    // MARK: Requests of the engine

    /// Sends what the engine asks for. Returns false for a request that is not the
    /// network's to handle.
    func perform(_ request: Request) -> Bool {
        @discardableResult
        func message(_ name: String, _ fields: [(String, Any)] = [], quiet: Bool = false) -> UInt32? {
            guard let connection, connection.isConnected() else { return nil }
            let message = P7Message(withName: name, spec: spec)
            for (field, value) in fields { message.addParameter(field: field, value: value) }
            _ = connection.send(message: message)
            let transaction = message.uint32(forField: "wired.transaction")
            if quiet, let transaction { quietTransactions.insert(transaction) }
            return transaction
        }

        switch request {
        case .joinChat(let id):
            message("wired.chat.join_chat", [("wired.chat.id", id)])
        case .leaveChat(let id):
            message("wired.chat.leave_chat", [("wired.chat.id", id)])
        case .say(let chat, let text):
            message("wired.chat.send_say", [("wired.chat.id", chat), ("wired.chat.say", text)])
        case .action(let chat, let text):
            message("wired.chat.send_me", [("wired.chat.id", chat), ("wired.chat.me", text)])
        case .setTopic(let chat, let text):
            message("wired.chat.set_topic", [("wired.chat.id", chat), ("wired.chat.topic.topic", text)])
        case .setNick(let nick):
            account.nick = nick
            connection?.nick = nick
            message("wired.user.set_nick", [("wired.user.nick", nick)])
        case .setStatus(let status):
            account.status = status
            connection?.status = status
            message("wired.user.set_status", [("wired.user.status", status)])
        case .privateMessage(let userID, let text):
            message("wired.message.send_message", [("wired.user.id", userID), ("wired.message.message", text)])
        case .broadcast(let text):
            message("wired.message.send_broadcast", [("wired.message.broadcast", text)])
        case .getChats:
            message("wired.chat.get_chats")
        case .getBoards:
            message("wired.board.get_boards")
        case .subscribeBoards:
            message("wired.board.subscribe_boards", quiet: true)
        case .getThreads(let board):
            message("wired.board.get_threads", [("wired.board.board", board)])
        case .getThread(let id):
            message("wired.board.get_thread", [("wired.board.thread", id)])
        case .addThread(let board, let subject, let text):
            message("wired.board.add_thread", [("wired.board.board", board), ("wired.board.subject", subject), ("wired.board.text", text)])
        case .addPost(let thread, let subject, let text):
            message("wired.board.add_post", [("wired.board.thread", thread), ("wired.board.subject", subject), ("wired.board.text", text)])
        case .listDirectory(let path):
            message("wired.file.list_directory", [("wired.file.path", path)])
        case .search(let number, let query, let folder):
            // The folder is known since 3.5. Earlier servers read the message without it, and search everywhere.
            let fields: [(String, Any)] = [("wired.file.query", query)] + (folder.map { [("wired.file.path", $0)] } ?? [])
            search = message("wired.file.search", fields).map { FileQuery(transaction: $0, number: number, query: query, folder: folder) }
        case .getFileInfo(let path):
            message("wired.file.get_info", [("wired.file.path", path)])
        case .getUserInfo(let id):
            message("wired.user.get_info", [("wired.user.id", id)])
        case .resolveShared(let number, let target):
            switch target {
            case let .thread(board, thread, post):
                guard let board else { return true }
                ask("wired.board.get_threads", [("wired.board.board", board)],
                    .threads(number: number, board: board, thread: thread, post: post, found: nil))
            case .file(let path):
                ask("wired.file.get_info", [("wired.file.path", path)], .info(number: number, path: path))
            }
        case .download(let remote, let local, let size):
            transfers.download(remote: remote, local: local, expectedSize: size)
        case .upload(let local, let remoteDirectory):
            transfers.upload(local: local, remoteDirectory: remoteDirectory)
        case .cancelTransfer(let id):
            transfers.cancel(id)
        case .reconnect:
            reconnectNow()
        case .saveBookmark, .listBookmarks, .quit, .sleep, .waitTransfers:
            return false
        }
        return true
    }

    // MARK: Shared things

    /// Asks the server a question about a shared thing; its answers do not go to the views.
    private func ask(_ name: String, _ fields: [(String, Any)], _ resolution: Resolution) {
        guard let connection, connection.isConnected() else { return }
        let message = P7Message(withName: name, spec: spec)
        for (field, value) in fields { message.addParameter(field: field, value: value) }
        _ = connection.send(message: message)
        if let transaction = message.uint32(forField: "wired.transaction") { resolutions[transaction] = resolution }
    }

    private func resolve(_ message: P7Message, transaction: UInt32) {
        guard let resolution = resolutions[transaction] else { return }
        let name = message.name ?? ""
        switch resolution {
        case let .threads(number, board, thread, post, found):
            if name == "wired.board.thread_list", message.uuid(forField: "wired.board.thread")?.uppercased() == thread.uppercased() {
                resolutions[transaction] = .threads(number: number, board: board, thread: thread, post: post,
                                                    found: self.thread(from: message))
            } else if name == "wired.board.thread_list.done" {
                resolutions[transaction] = nil
                guard let found else { return deliver(.sharedResolved(number, .gone)) }
                guard let post else {
                    return deliver(.sharedResolved(number, .thread(subject: found.subject, nick: found.nick, date: found.date,
                                                                   replies: found.replies)))
                }
                ask("wired.board.get_thread", [("wired.board.thread", thread)],
                    .posts(number: number, subject: found.subject, post: post, found: nil))
            }
        case let .posts(number, subject, post, found):
            if name == "wired.board.post_list", message.uuid(forField: "wired.board.post")?.uppercased() == post.uppercased() {
                resolutions[transaction] = .posts(number: number, subject: subject, post: post,
                                                  found: Post(nick: message.string(forField: "wired.user.nick") ?? "",
                                                              date: message.date(forField: "wired.board.post_date"), text: ""))
            } else if name == "wired.board.post_list.done" {
                resolutions[transaction] = nil
                guard let found else { return deliver(.sharedResolved(number, .gone)) }
                deliver(.sharedResolved(number, .post(subject: subject, nick: found.nick, date: found.date)))
            }
        case let .info(number, path):
            guard name == "wired.file.info" else { return }
            resolutions[transaction] = nil
            deliver(.sharedResolved(number, Session.detail(of: fileEntry(message, path: path))))
        case let .listing(number, path, found):
            if name == "wired.file.file_list", let listed = message.string(forField: "wired.file.path"), listed == path {
                resolutions[transaction] = .listing(number: number, path: path, found: fileEntry(message, path: listed))
            } else if name == "wired.file.file_list.done" {
                resolutions[transaction] = nil
                deliver(.sharedResolved(number, found.map(Session.detail(of:)) ?? .gone))
            }
        }
    }

    private func resolutionFailed(_ resolution: Resolution, error: String) {
        let number: Int
        switch resolution {
        case .threads(let value, _, _, _, _), .posts(let value, _, _, _), .listing(let value, _, _): number = value
        case let .info(value, path):
            // An account may list a folder without the right to get information: the folder says it.
            if error == "wired.error.permission_denied" {
                let name = Format.lastComponent(path)
                let folder = String(path.dropLast(name.count))
                ask("wired.file.list_directory", [("wired.file.path", folder.count > 1 ? String(folder.dropLast()) : "/")],
                    .listing(number: value, path: path, found: nil))
                return
            }
            number = value
        }
        if error == "wired.error.permission_denied" {
            deliver(.sharedResolved(number, .notAllowed))
        } else if error.hasSuffix("_not_found") {
            deliver(.sharedResolved(number, .gone))
        }
    }

    private static func detail(of entry: FileEntry) -> SharedDetail {
        entry.kind.isFolder ? .folder(items: entry.itemCount) : .file(size: entry.size)
    }

    /// Reports the progress of a transfer to the engine; may be called from any thread.
    func report(_ progress: TransferProgress) {
        DispatchQueue.main.async { self.deliver(.transfer(progress)) }
    }

    var protocolSpec: P7Spec { spec }
}

// MARK: Details of files and users

private extension Session {
    func fileDetails(_ message: P7Message) -> Details {
        let path = message.string(forField: "wired.file.path") ?? ""
        let kind = Session.fileKind(message.enumeration(forField: "wired.file.type"))
        var rows: [(String, String)] = [("Path", path), ("Kind", kind.label)]
        if kind.isFolder {
            if let count = message.uint32(forField: "wired.file.directory_count") { rows.append(("Items", "\(count)")) }
        } else if let size = message.uint64(forField: "wired.file.data_size") {
            rows.append(("Size", "\(Format.bytes(size)) (\(size) bytes)"))
        }
        if let created = dateText(message.date(forField: "wired.file.creation_time")) { rows.append(("Created", created)) }
        if let modified = dateText(message.date(forField: "wired.file.modification_time")) { rows.append(("Modified", modified)) }
        if let comment = message.string(forField: "wired.file.comment"), !comment.isEmpty { rows.append(("Comment", comment)) }
        if let owner = message.string(forField: "wired.file.owner"), !owner.isEmpty { rows.append(("Owner", owner)) }
        if let group = message.string(forField: "wired.file.group"), !group.isEmpty { rows.append(("Group", group)) }
        return Details(title: "File information", rows: rows)
    }

    func userDetails(_ message: P7Message) -> Details {
        var rows: [(String, String)] = []
        if let nick = message.string(forField: "wired.user.nick") { rows.append(("Nick", nick)) }
        if let status = message.string(forField: "wired.user.status"), !status.isEmpty { rows.append(("Status", status)) }
        if let login = message.string(forField: "wired.user.login") { rows.append(("Login", login)) }
        if let ip = message.string(forField: "wired.user.ip"), !ip.isEmpty { rows.append(("Address", ip)) }
        if let host = message.string(forField: "wired.user.host"), !host.isEmpty { rows.append(("Host", host)) }
        let application = [message.string(forField: "wired.info.application.name"),
                           message.string(forField: "wired.info.application.version")].compactMap { $0 }.joined(separator: " ")
        if !application.isEmpty { rows.append(("Client", application)) }
        let system = [message.string(forField: "wired.info.os.name"), message.string(forField: "wired.info.os.version"),
                      message.string(forField: "wired.info.arch")].compactMap { $0 }.joined(separator: " ")
        if !system.isEmpty { rows.append(("System", system)) }
        if let cipher = message.string(forField: "wired.user.cipher.name"), !cipher.isEmpty { rows.append(("Cipher", cipher)) }
        if let login = dateText(message.date(forField: "wired.user.login_time")) { rows.append(("Connected", login)) }
        if let idle = dateText(message.date(forField: "wired.user.idle_time")) { rows.append(("Last active", idle)) }
        return Details(title: "User information", rows: rows)
    }
}
