import XCTest
@testable import WireCore

/// Drives the engine as the network and the keyboard would, and records what it asks for
/// and what it prints.
final class Harness {
    let engine = Engine()
    var requests: [Request] = []
    var printed: [String] = []

    init() {
        engine.onRequest = { [unowned self] in self.requests.append($0) }
        engine.onLine = { [unowned self] buffer, line in self.printed.append("[\(buffer.label)] \(line.plain)") }
        engine.clock = { Date(timeIntervalSince1970: 1_800_000_000) }
        engine.timeZone = TimeZone(identifier: "UTC")!
    }

    /// Connects, receives the list of rooms and the users of the public chat.
    func connect(nick: String = "me") {
        engine.receive(.connecting("guest@example.org"))
        engine.receive(.connected(ServerSummary(name: "The Workshop", keyExchange: "classical"), userID: 7, nick: nick))
        engine.receive(.chatList(id: 1, name: "Public Chat"))
        engine.receive(.chatList(id: 2, name: "Back Room"))
        engine.receive(.chatListDone)
        engine.receive(.userList(chat: 1, User(id: 7, nick: nick)))
        engine.receive(.userList(chat: 1, User(id: 8, nick: "Ana", color: 1)))
        engine.receive(.userList(chat: 1, User(id: 9, nick: "Bip", idle: true)))
        engine.receive(.userListDone(chat: 1))
        requests.removeAll()
        printed.removeAll()
    }

    func type(_ line: String) {
        engine.submit(line)
    }

    var lastPrinted: String { printed.last ?? "" }

    static let thread = ThreadSummary(id: "T1", board: "News", subject: "Plans", nick: "Ada")

    func receiveThread(text: String = "Hello", posts: [Post] = []) {
        engine.receive(.thread(id: "T1", text: text))
        for post in posts { engine.receive(.post(thread: "T1", post)) }
        engine.receive(.postListDone(thread: "T1"))
    }

    func openThread(text: String = "Hello", posts: [Post] = []) {
        type("/threads News")
        engine.receive(.threadList(Harness.thread))
        engine.receive(.threadListDone)
        type("/read 1")
        receiveThread(text: text, posts: posts)
    }
}

final class EngineTests: XCTestCase {
    func testConnectingJoinsThePublicChatAndShowsIt() {
        let harness = Harness()
        harness.engine.receive(.connecting("guest@example.org"))
        XCTAssertEqual(harness.engine.link, .connecting)
        harness.engine.receive(.connected(ServerSummary(name: "The Workshop"), userID: 7, nick: "me"))
        XCTAssertEqual(harness.requests, [.getChats, .joinChat(1), .subscribeBoards])
        XCTAssertEqual(harness.engine.link, .online)
        XCTAssertEqual(harness.engine.current.kind, .chat(1))
        XCTAssertFalse(harness.engine.isSettled)
        harness.engine.receive(.userList(chat: 1, User(id: 7, nick: "me")))
        harness.engine.receive(.userListDone(chat: 1))
        XCTAssertTrue(harness.engine.isSettled)
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] -- You are in Public Chat with 0 others.")
    }

    func testTextIsSaidInTheRoomShown() {
        let harness = Harness()
        harness.connect()
        harness.type("hello there")
        XCTAssertEqual(harness.requests, [.say(chat: 1, text: "hello there")])
        // Nothing is shown until the server sends the line back.
        XCTAssertEqual(harness.printed, [])
        harness.engine.receive(.say(chat: 1, userID: 7, text: "hello there"))
        XCTAssertEqual(harness.printed, ["[#Public Chat] <me> hello there"])
        XCTAssertEqual(harness.engine.current.lines.last?.own, true)
    }

    func testSayFromOthersAndActions() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.say(chat: 1, userID: 8, text: "hi"))
        harness.engine.receive(.action(chat: 1, userID: 9, text: "beeps"))
        harness.engine.receive(.say(chat: 1, userID: 99, text: "who am I"))
        XCTAssertEqual(harness.printed, ["[#Public Chat] <Ana> hi", "[#Public Chat] * Bip beeps", "[#Public Chat] <user 99> who am I"])
        harness.type("/me waves")
        XCTAssertEqual(harness.requests, [.action(chat: 1, text: "waves")])
    }

    func testRemoteTextCannotDriveTheTerminal() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.say(chat: 1, userID: 8, text: "a\u{1B}[2Jb\u{07}"))
        XCTAssertEqual(harness.printed, ["[#Public Chat] <Ana> a[2Jb"])
        harness.engine.receive(.userJoin(chat: 1, User(id: 10, nick: "evil\u{1B}]0;title\u{07}")))
        XCTAssertFalse(harness.lastPrinted.contains("\u{1B}"))
        harness.engine.receive(.topic(chat: 1, nick: "Ana", text: "x\u{1B}[31my"))
        XCTAssertFalse(harness.engine.titleText.contains("\u{1B}"))
    }

    func testTheNameOfAFileCannotDriveTheTerminal() {
        let harness = Harness()
        harness.connect()
        let name = "a\u{1B}[2J\u{07}.txt"
        harness.engine.receive(.transfer(TransferProgress(id: 1, direction: .download, name: name, state: .failed("no \u{1B}c"), destination: "/tmp/" + name)))
        harness.engine.receive(.transfer(TransferProgress(id: 2, direction: .download, name: name, state: .finished, destination: "/tmp/" + name)))
        harness.engine.receive(.fileList(FileEntry(path: "/x\u{1B}[31m", kind: .directory)))
        harness.engine.receive(.fileListDone(path: "/\u{1B}]0;t\u{07}", available: 0))
        harness.type("/get 1")
        harness.type("/files")
        XCTAssertFalse(harness.printed.isEmpty)
        for text in harness.printed + [harness.engine.titleText] {
            XCTAssertFalse(text.contains("\u{1B}") || text.contains("\u{07}"), text.debugDescription)
        }
    }

    func testMultiLineMessageBecomesSeveralLines() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.say(chat: 1, userID: 8, text: "one\ntwo"))
        XCTAssertEqual(harness.printed, ["[#Public Chat] <Ana> one", "[#Public Chat] <Ana> two"])
    }

    func testUsersComeAndGo() {
        let harness = Harness()
        harness.connect()
        XCTAssertEqual(harness.engine.users(inChat: 1).map { $0.nick }, ["me", "Ana", "Bip"])
        harness.engine.receive(.userJoin(chat: 1, User(id: 10, nick: "Zoé")))
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] -- Zoé joined.")
        harness.engine.receive(.userLeave(chat: 1, id: 8))
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] -- Ana left.")
        harness.engine.receive(.userRemoved(chat: 1, id: 9, by: 10, reason: "spam", how: "kicked"))
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] -- Bip was kicked by Zoé: spam.")
        XCTAssertEqual(harness.engine.users(inChat: 1).map { $0.nick }, ["me", "Zoé"])
        XCTAssertEqual(harness.engine.sidebarUsers?.count, 2)
    }

    func testNickChangeRenamesTheConversation() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.privateMessage(userID: 8, text: "psst"))
        harness.engine.receive(.userStatus(chat: 1, User(id: 8, nick: "Anna")))
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] -- Ana is now known as Anna.")
        XCTAssertTrue(harness.engine.buffers.contains { $0.kind == .conversation("Anna") })
        XCTAssertFalse(harness.engine.buffers.contains { $0.kind == .conversation("Ana") })
        // A status change without a new nick says nothing.
        let count = harness.printed.count
        harness.engine.receive(.userStatus(chat: 1, User(id: 8, nick: "Anna", status: "away", idle: true)))
        XCTAssertEqual(harness.printed.count, count)
        XCTAssertEqual(harness.engine.user(id: 8)?.idle, true)
    }

    func testStatusOfSomebodyNotInTheRoomDoesNotAddThem() {
        let harness = Harness()
        harness.connect()
        // The connection a transfer runs on has a number of its own and joins no room.
        harness.engine.receive(.userStatus(chat: 1, User(id: 50, nick: "me")))
        XCTAssertEqual(harness.engine.users(inChat: 1).map { $0.id }, [7, 8, 9])
        XCTAssertEqual(harness.printed, [])
    }

    func testTopic() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.topic(chat: 1, nick: "Ana", text: "Saturday session"))
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] -- Topic: Saturday session (set by Ana)")
        XCTAssertEqual(harness.engine.titleText, "The Workshop | #Public Chat | Saturday session")
        harness.engine.receive(.topic(chat: 1, nick: "Bip", text: "Sunday session"))
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] -- Bip changed the topic to: Sunday session")
        harness.type("/topic")
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] -- Topic: Sunday session (set by Bip)")
        harness.type("/topic New one")
        XCTAssertEqual(harness.requests, [.setTopic(chat: 1, text: "New one")])
    }

    func testPrivateMessagesOpenAConversationAndCountAsUnread() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.privateMessage(userID: 8, text: "psst"))
        harness.engine.receive(.privateMessage(userID: 8, text: "are you there?"))
        XCTAssertEqual(harness.printed, ["[@Ana] <Ana> psst", "[@Ana] <Ana> are you there?"])
        XCTAssertEqual(harness.engine.unreadPrivate, 2)
        XCTAssertEqual(harness.engine.current.kind, .chat(1))
        XCTAssertTrue(harness.engine.tabsText.contains("@Ana(2)"))

        harness.type("/query ana")
        XCTAssertEqual(harness.engine.current.kind, .conversation("Ana"))
        XCTAssertEqual(harness.engine.unreadPrivate, 0)
        harness.type("yes")
        XCTAssertEqual(harness.requests, [.privateMessage(userID: 8, text: "yes")])
        XCTAssertEqual(harness.lastPrinted, "[@Ana] <me> yes")
    }

    func testMsgCommandFindsNicksLoosely() {
        let harness = Harness()
        harness.connect()
        harness.type("/msg bip hello")
        harness.type("/msg An hello")
        XCTAssertEqual(harness.requests, [.privateMessage(userID: 9, text: "hello"), .privateMessage(userID: 8, text: "hello")])
        // The conversation is opened but the view shown does not change.
        XCTAssertEqual(harness.engine.current.kind, .chat(1))
        harness.type("/msg Nobody hello")
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] !! Nobody connected is called \"Nobody\".")
    }

    func testOneConversationPerPerson() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.privateMessage(userID: 8, text: "a"))
        harness.engine.receive(.privateMessage(userID: 9, text: "b"))
        harness.type("/msg Ana c")
        let conversations = harness.engine.buffers.filter { if case .conversation = $0.kind { return true } else { return false } }
        XCTAssertEqual(conversations.map { $0.title }, ["Ana", "Bip"])
        XCTAssertEqual(conversations[0].lines.count, 2)
    }

    func testJoinLeaveAndRooms() {
        let harness = Harness()
        harness.connect()
        harness.type("/rooms")
        XCTAssertTrue(harness.printed.contains("[#Public Chat] --   1  Public Chat  (joined)"))
        XCTAssertTrue(harness.printed.contains("[#Public Chat] --   2  Back Room"))
        harness.requests.removeAll()

        harness.type("/join back")
        XCTAssertEqual(harness.requests, [.joinChat(2)])
        XCTAssertEqual(harness.engine.current.kind, .chat(2))
        XCTAssertEqual(harness.engine.current.title, "Back Room")
        XCTAssertEqual(harness.engine.wantedChats, [1, 2])
        harness.engine.receive(.userList(chat: 2, User(id: 7, nick: "me")))
        harness.engine.receive(.userListDone(chat: 2))
        harness.type("in the back")
        XCTAssertEqual(harness.requests.last, .say(chat: 2, text: "in the back"))

        harness.type("/join nowhere")
        XCTAssertEqual(harness.lastPrinted, "[#Back Room] !! No room is called \"nowhere\". /rooms lists them.")

        harness.requests.removeAll()
        harness.type("/leave")
        XCTAssertEqual(harness.requests, [.leaveChat(2)])
        XCTAssertFalse(harness.engine.buffers.contains { $0.kind == .chat(2) })
        XCTAssertEqual(harness.engine.wantedChats, [1])
        // What the server still sends about a room that was left is ignored.
        let count = harness.printed.count
        harness.engine.receive(.say(chat: 2, userID: 8, text: "late"))
        XCTAssertEqual(harness.printed.count, count)
    }

    func testViewsAreSwitchedByNumberNameAndOrder() {
        let harness = Harness()
        harness.connect()
        XCTAssertEqual(harness.engine.buffers.map { $0.tabName }, ["server", "#Public Chat", "boards", "files"])
        harness.type("/win 1")
        XCTAssertEqual(harness.engine.current.kind, .server)
        harness.type("/win files")
        XCTAssertEqual(harness.engine.current.kind, .files)
        harness.type("/next")
        XCTAssertEqual(harness.engine.current.kind, .server)
        harness.type("/prev")
        XCTAssertEqual(harness.engine.current.kind, .files)
        harness.type("/win 9")
        XCTAssertEqual(harness.lastPrinted, "[files] !! There is no view number 9.")
        XCTAssertEqual(harness.engine.tabsText, "1:server 2:#Public Chat 3:boards [4:files]")
    }

    func testUnreadCountsOnlyWhatIsNotShown() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.say(chat: 1, userID: 8, text: "seen"))
        XCTAssertEqual(harness.engine.current.unread, 0)
        harness.type("/win server")
        harness.engine.receive(.say(chat: 1, userID: 8, text: "missed"))
        harness.engine.receive(.userJoin(chat: 1, User(id: 10, nick: "Zoé")))
        XCTAssertTrue(harness.engine.tabsText.contains("2:#Public Chat(1)"))
        harness.type("/win 2")
        XCTAssertFalse(harness.engine.tabsText.contains("(1)"))
    }

    func testBoardsBrowsing() {
        let harness = Harness()
        harness.connect()
        harness.type("/boards")
        XCTAssertEqual(harness.requests, [.getBoards])
        XCTAssertEqual(harness.engine.current.kind, .boards)
        harness.engine.receive(.boardList(Board(name: "Welcome")))
        harness.engine.receive(.boardList(Board(name: "Classifieds", writable: false)))
        harness.engine.receive(.boardListDone)
        XCTAssertTrue(harness.printed.contains("[boards]    1  Classifieds  (read only)"))
        XCTAssertTrue(harness.printed.contains("[boards]    2  Welcome"))

        harness.requests.removeAll()
        harness.type("2")
        XCTAssertEqual(harness.requests, [.getThreads(board: "Welcome")])
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        let recent = Date(timeIntervalSince1970: 1_700_100_000)
        harness.engine.receive(.threadList(ThreadSummary(id: "t-old", board: "Welcome", subject: "Old", nick: "Ana", replies: 1, date: old)))
        harness.engine.receive(.threadList(ThreadSummary(id: "t-new", board: "Welcome", subject: "New", nick: "Bip", replies: 0, date: recent)))
        harness.engine.receive(.threadListDone)
        // The thread that moved last comes first.
        XCTAssertEqual(harness.engine.threads.map { $0.id }, ["t-new", "t-old"])
        XCTAssertTrue(harness.printed.contains("[boards]       by Ana, 2023-11-14 22:13, 1 reply"))

        harness.requests.removeAll()
        harness.printed.removeAll()
        harness.type("2")
        XCTAssertEqual(harness.requests, [.getThread(id: "t-old")])
        harness.engine.receive(.thread(id: "t-old", text: "First post\nsecond line"))
        harness.engine.receive(.post(thread: "t-old", Post(nick: "Bip", date: recent, text: "A reply")))
        harness.engine.receive(.postListDone(thread: "t-old"))
        XCTAssertEqual(Array(harness.printed.prefix(9)), [
            "[boards] == Old",
            "[boards] Board: Welcome",
            "[boards] ",
            "[boards] == 1  Ana, 2023-11-14 22:13",
            "[boards]   First post",
            "[boards]   second line",
            "[boards] ",
            "[boards] == 2  Bip, 2023-11-16 02:00",
            "[boards]   A reply"
        ])
        XCTAssertTrue(harness.engine.current.fromTop)
    }

    func testReplyAndNewThread() {
        let harness = Harness()
        harness.connect()
        harness.type("/reply too soon")
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] !! Open a thread first: /read <number>.")

        harness.type("/threads Welcome")
        harness.engine.receive(.threadList(ThreadSummary(id: "t1", board: "Welcome", subject: "Hello", nick: "Ana")))
        harness.engine.receive(.threadListDone)
        harness.type("/read 1")
        harness.engine.receive(.thread(id: "t1", text: "Hi"))
        harness.engine.receive(.postListDone(thread: "t1"))
        harness.requests.removeAll()

        harness.type("/reply Thanks!")
        XCTAssertEqual(harness.requests, [.addPost(thread: "t1", subject: "Re: Hello", text: "Thanks!"), .getThread(id: "t1")])
        // The server's notice of our own reply does not ask for the thread a third time.
        harness.requests.removeAll()
        harness.engine.receive(.threadChanged(thread: "t1", board: "Welcome", subject: "Hello", replies: 1, nick: "me"))
        XCTAssertEqual(harness.requests, [])
        // Somebody else's reply to the thread being read refreshes it.
        harness.engine.receive(.threadChanged(thread: "t1", board: "Welcome", subject: "Hello", replies: 2, nick: "Bip"))
        XCTAssertEqual(harness.requests, [.getThread(id: "t1")])

        harness.requests.removeAll()
        harness.type("/post Welcome | A subject | Some text")
        XCTAssertEqual(harness.requests, [.addThread(board: "Welcome", subject: "A subject", text: "Some text"), .getThreads(board: "Welcome")])
    }

    func testThreadFromAFile() throws {
        let harness = Harness()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wire-post-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        try "First line | with a bar\n\n- été\n".write(to: file, atomically: true, encoding: .utf8)
        harness.type("/postfile Welcome | News | \(file.path)")
        XCTAssertEqual(harness.requests, [], "nothing before the connection")

        harness.connect()
        harness.requests.removeAll()
        harness.type("/postfile Welcome | News | \(file.path)")
        XCTAssertEqual(harness.requests, [.addThread(board: "Welcome", subject: "News", text: "First line | with a bar\n\n- été"),
                                          .getThreads(board: "Welcome")])

        // Nothing is sent of a file that is missing, empty, binary or far too long.
        harness.requests.removeAll()
        harness.type("/postfile Welcome | News | \(file.path).none")
        for content in [Data(), Data(" \n".utf8), Data([0xFF, 0xFE, 0x00]), Data(repeating: 65, count: PostFile.largestSize + 1)] {
            try content.write(to: file)
            harness.type("/postfile Welcome | News | \(file.path)")
            XCTAssertTrue(harness.lastPrinted.contains("!!"), harness.lastPrinted)
        }
        XCTAssertEqual(harness.requests, [])
    }

    func testBoardNoticesGoToTheBoardsView() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.threadAdded(ThreadSummary(id: "t9", board: "Welcome", subject: "News", nick: "Ana")))
        XCTAssertEqual(harness.lastPrinted, "[boards] -- New thread in Welcome: \"News\" by Ana.")
        harness.engine.receive(.threadChanged(thread: "t9", board: "Welcome", subject: "News", replies: 1, nick: "Bip"))
        XCTAssertEqual(harness.lastPrinted, "[boards] -- New reply in Welcome: \"News\" by Bip.")
        // An edit (no post attached) is not announced.
        let count = harness.printed.count
        harness.engine.receive(.threadChanged(thread: "t9", board: "Welcome", subject: "News", replies: 1, nick: nil))
        XCTAssertEqual(harness.printed.count, count)
    }

    func testFilesBrowsing() {
        let harness = Harness()
        harness.connect()
        harness.type("/files")
        XCTAssertEqual(harness.requests, [.listDirectory("/")])
        harness.engine.receive(.fileList(FileEntry(path: "/Uploads", kind: .uploads, itemCount: 0)))
        harness.engine.receive(.fileList(FileEntry(path: "/Docs", kind: .directory, itemCount: 2)))
        harness.engine.receive(.fileList(FileEntry(path: "/notes.txt", kind: .file, size: 1500)))
        harness.engine.receive(.fileListDone(path: "/", available: 50_000_000_000))
        XCTAssertTrue(harness.printed.contains("[files] == Files: /"))
        XCTAssertTrue(harness.printed.contains("[files]    1  dir        2 items  Docs/"))
        XCTAssertTrue(harness.printed.contains("[files]    2  file        1.5 KB  notes.txt"))
        XCTAssertTrue(harness.printed.contains("[files]    3  uploads    0 items  Uploads/"))
        XCTAssertTrue(harness.lastPrinted.hasPrefix("[files] 50 GB available."))

        harness.requests.removeAll()
        harness.type("1")
        harness.type("2")
        harness.type("/cd Docs/Old")
        harness.type("/info 2")
        XCTAssertEqual(harness.requests, [.listDirectory("/Docs"), .getFileInfo("/notes.txt"), .listDirectory("/Docs/Old"), .getFileInfo("/notes.txt")])

        harness.engine.receive(.fileListDone(path: "/Docs", available: 0))
        XCTAssertEqual(harness.engine.directory, "/Docs")
        XCTAssertEqual(harness.engine.titleText, "The Workshop | files: /Docs")
        harness.requests.removeAll()
        harness.type("/cd ..")
        XCTAssertEqual(harness.requests, [.listDirectory("/")])
    }

    func testGetAndPutResolveTheirPaths() {
        let harness = Harness()
        harness.connect()
        harness.type("/files")
        harness.engine.receive(.fileList(FileEntry(path: "/Docs", kind: .directory, itemCount: 2)))
        harness.engine.receive(.fileList(FileEntry(path: "/notes.txt", kind: .file, size: 1500)))
        harness.engine.receive(.fileListDone(path: "/", available: 0))
        harness.requests.removeAll()

        harness.type("/get 2")
        harness.type("/get notes.txt /tmp/n.txt")
        harness.type("/get /Other/x.bin")
        harness.type("/put ~/a.txt")
        harness.type("/put ~/a.txt Docs")
        XCTAssertEqual(harness.requests, [
            .download(remote: "/notes.txt", local: nil, size: 1500),
            .download(remote: "/notes.txt", local: "/tmp/n.txt", size: 1500),
            .download(remote: "/Other/x.bin", local: nil, size: nil),
            .upload(local: "~/a.txt", remoteDirectory: "/"),
            .upload(local: "~/a.txt", remoteDirectory: "/Docs")
        ])
        harness.requests.removeAll()
        harness.type("/get 1")
        XCTAssertEqual(harness.requests, [])
        XCTAssertTrue(harness.lastPrinted.contains("is a folder"))
    }

    func testTransferProgress() {
        let harness = Harness()
        harness.connect()
        var progress = TransferProgress(id: 1, direction: .download, name: "big.bin", total: 1000, destination: "/tmp/big.bin")
        harness.engine.receive(.transfer(progress))
        XCTAssertEqual(harness.printed.filter { $0.hasPrefix("[files]") }, ["[files] -- get big.bin: starting"])
        XCTAssertNotNil(harness.engine.activeTransfer)

        progress.state = .queued(position: 2)
        harness.engine.receive(.transfer(progress))
        XCTAssertEqual(harness.lastPrinted, "[files] -- get big.bin: queued at position 2")

        progress.state = .running
        progress.resumedFrom = 250
        progress.done = 250
        harness.engine.receive(.transfer(progress))
        let afterStart = harness.printed.count
        // Further reports only change the status line.
        progress.done = 500
        harness.engine.receive(.transfer(progress))
        XCTAssertEqual(harness.printed.count, afterStart)
        XCTAssertEqual(harness.engine.activeTransfer?.done, 500)

        progress.state = .finished
        progress.done = 1000
        harness.engine.receive(.transfer(progress))
        XCTAssertNil(harness.engine.activeTransfer)
        XCTAssertTrue(harness.printed.contains("[files] -- get big.bin: resuming at 250 B"))
        XCTAssertTrue(harness.printed.contains("[files] -- get big.bin: done, 1 KB, resumed at 250 B -> /tmp/big.bin"))
        // The end of a transfer is also said where the user is.
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] -- get big.bin: done, 1 KB, resumed at 250 B -> /tmp/big.bin")
    }

    func testBatchModePrintsEveryProgressReport() {
        let harness = Harness()
        harness.connect()
        harness.engine.progressLines = true
        var progress = TransferProgress(id: 1, direction: .upload, name: "a.bin", done: 0, total: 2000, state: .running)
        harness.engine.receive(.transfer(progress))
        progress.done = 1000
        progress.speed = 512
        harness.engine.receive(.transfer(progress))
        XCTAssertEqual(harness.lastPrinted, "[files] -- put a.bin: [########........]  50% 1 KB of 2 KB, 512 B/s")
    }

    func testFailedTransferIsAnError() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.transfer(TransferProgress(id: 1, direction: .download, name: "x", state: .failed("file not found"))))
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] !! get x: failed: file not found")
    }

    func testLosingTheLinkAndComingBack() {
        let harness = Harness()
        harness.connect()
        harness.type("/join 2")
        harness.requests.removeAll()

        harness.engine.receive(.connectionLost("timeout"))
        XCTAssertEqual(harness.engine.link, .offline)
        XCTAssertEqual(harness.engine.linkText, "DISCONNECTED")
        XCTAssertEqual(harness.engine.users(inChat: 1), [])
        harness.type("hello?")
        XCTAssertEqual(harness.requests, [])
        XCTAssertEqual(harness.lastPrinted, "[#Back Room] !! Not connected.")

        harness.engine.receive(.reconnecting(seconds: 4, attempt: 2))
        XCTAssertEqual(harness.engine.linkText, "DISCONNECTED, retry 2 in 4s")
        harness.engine.receive(.connectFailed("Connection refused"))
        XCTAssertEqual(harness.lastPrinted, "[server] !! Could not connect: Connection refused")

        // Back: the rooms that were joined are joined again, the view shown is kept.
        harness.engine.receive(.connected(ServerSummary(name: "The Workshop"), userID: 12, nick: "me"))
        XCTAssertEqual(harness.requests, [.getChats, .joinChat(1), .joinChat(2), .subscribeBoards])
        XCTAssertEqual(harness.engine.current.kind, .chat(2))
        XCTAssertEqual(harness.engine.ownID, 12)
        XCTAssertEqual(harness.engine.linkText, "me")
    }

    func testRefusedConnectionShowsTheExplanation() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.connectionRefused(["The identity changed.", "Not connecting."]))
        XCTAssertEqual(harness.engine.link, .refused)
        XCTAssertEqual(harness.engine.current.kind, .server)
        XCTAssertEqual(Array(harness.printed.suffix(2)), ["[server] !! The identity changed.", "[server] !! Not connecting."])
    }

    func testServerErrorsAreShownWhereTheUserIs() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.error(name: "wired.error.permission_denied", text: ""))
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] !! Server error: permission denied")
        harness.engine.receive(.error(name: "wired.error.file_not_found", text: "No such file"))
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] !! Server error: file not found (No such file)")
    }

    func testCommandsThatNeedAContext() {
        let harness = Harness()
        harness.connect()
        harness.type("/win server")
        harness.type("hello")
        XCTAssertTrue(harness.lastPrinted.hasPrefix("[server] !! This view takes commands only."))
        harness.type("/me waves")
        XCTAssertEqual(harness.lastPrinted, "[server] !! /me works in a chat room.")
        harness.type("/who")
        XCTAssertEqual(harness.lastPrinted, "[server] !! /who works in a chat room.")
        harness.type("/close")
        XCTAssertEqual(harness.lastPrinted, "[server] !! This view cannot be closed.")
        harness.type("/win boards")
        harness.type("hello")
        XCTAssertTrue(harness.lastPrinted.hasPrefix("[boards] !! Type a number"))
        XCTAssertEqual(harness.requests, [])
    }

    func testWhoListsTheRoom() {
        let harness = Harness()
        harness.connect()
        harness.type("/who")
        XCTAssertEqual(harness.printed, ["[#Public Chat] -- 3 in Public Chat:", "[#Public Chat] --   me",
                                         "[#Public Chat] --   Ana", "[#Public Chat] --   Bip (idle)"])
    }

    func testHelpListsEveryCommand() {
        let harness = Harness()
        harness.connect()
        harness.type("/help")
        let text = harness.printed.joined(separator: "\n")
        for entry in CommandParser.help {
            XCTAssertTrue(text.contains("/" + entry.name), entry.name)
        }
        harness.printed.removeAll()
        harness.type("/help msg")
        XCTAssertEqual(harness.printed.first, "[#Public Chat] -- /msg <nick> <text>")
        XCTAssertTrue(harness.printed.contains("[#Public Chat] --   Also: /m"))
    }

    func testAppRequestsArePassedOn() {
        let harness = Harness()
        harness.connect()
        harness.type("/quit")
        harness.type("/bookmark work")
        harness.type("/bookmarks")
        harness.type("/reconnect")
        harness.type("/sleep 2")
        harness.type("/wait")
        XCTAssertEqual(harness.requests, [.quit, .saveBookmark("work"), .listBookmarks, .reconnect, .sleep(2), .waitTransfers])
    }

    func testCloseConversation() {
        let harness = Harness()
        harness.connect()
        harness.type("/query Ana")
        harness.type("/close")
        XCTAssertFalse(harness.engine.buffers.contains { $0.kind == .conversation("Ana") })
        XCTAssertEqual(harness.engine.current.kind, .chat(1))
    }

    func testScrollDirectionDependsOnTheView() {
        let harness = Harness()
        harness.connect()
        harness.engine.scroll(by: 5)
        XCTAssertEqual(harness.engine.current.scroll, 5)
        harness.engine.scroll(by: -10)
        XCTAssertEqual(harness.engine.current.scroll, 0)
        harness.type("/win boards")
        // A page is read downwards: page down moves away from its first line.
        harness.engine.scroll(by: -5)
        XCTAssertEqual(harness.engine.current.scroll, 5)
        harness.engine.scroll(by: 5)
        XCTAssertEqual(harness.engine.current.scroll, 0)
    }

    func testTheBoardsAndTheFilesAreListedWhenFirstShown() {
        let harness = Harness()
        harness.engine.loadsPages = true
        harness.connect()
        let (boards, files) = (harness.engine.buffers.count - 2, harness.engine.buffers.count - 1)
        harness.engine.show(index: boards)
        XCTAssertEqual(harness.requests, [.getBoards])
        harness.engine.show(index: files)
        harness.engine.show(index: boards)
        XCTAssertEqual(harness.requests, [.getBoards, .listDirectory("/")], "asked once, even before the answer")
        harness.engine.receive(.boardListDone)
        harness.engine.receive(.fileListDone(path: "/", available: 0))
        harness.requests.removeAll()
        // What was read stays there after a reconnection; what never came is asked again.
        harness.connect()
        harness.engine.showNext()
        XCTAssertEqual(harness.requests, [])

        let refused = Harness()
        refused.engine.loadsPages = true
        refused.connect()
        refused.type("/win files")
        refused.engine.receive(.error(name: "wired.error.permission_denied", text: ""))
        XCTAssertEqual(refused.lastPrinted, "[files] !! Server error: permission denied")
        refused.type("/win server")
        refused.type("/win files")
        XCTAssertEqual(refused.requests, [.listDirectory("/")])
        refused.connect()
        XCTAssertEqual(refused.engine.current.kind, .files)
        refused.type("/prev")
        refused.type("/next")
        XCTAssertEqual(refused.requests, [.getBoards], "the files were asked when the connection came back, the view being shown")
    }

    func testACommandThatListsAsksOnlyOnceAndABatchOnlyWhatItSays() {
        let harness = Harness()
        harness.engine.loadsPages = true
        harness.connect()
        harness.type("/boards")
        harness.type("/files /Docs")
        XCTAssertEqual(harness.requests, [.getBoards, .listDirectory("/Docs")])

        let batch = Harness()
        batch.connect()
        batch.type("/win boards")
        batch.type("/win files")
        XCTAssertEqual(batch.requests, [])
    }

    func testNickCompletionUsesTheRoomShown() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(.userJoin(chat: 1, User(id: 10, nick: "Aaron")))
        XCTAssertEqual(harness.engine.nicksToComplete, ["Ana", "Bip", "Aaron"], "in the order they came, without oneself")
        harness.type("/win server")
        XCTAssertEqual(harness.engine.nicksToComplete, ["Ana", "Bip", "Aaron"])
    }

    func testOnTheBoardsThoseWhoWriteComeFirst() {
        let harness = Harness()
        harness.connect()
        harness.openThread(posts: [Post(nick: "Zoé", text: "one"), Post(nick: "me", text: "two"), Post(nick: "Bip", text: "three")])
        XCTAssertEqual(harness.engine.nicksToComplete, ["Bip", "Zoé", "Ada", "Ana"])
    }

    func testFileCompletionUsesTheFolderShown() {
        let harness = Harness()
        harness.connect()
        XCTAssertEqual(harness.engine.fileCompletions(for: "a"), [], "nothing is listed yet")
        harness.engine.receive(.fileList(FileEntry(path: "/Docs", kind: .directory, size: 0, itemCount: 2, modified: nil)))
        harness.engine.receive(.fileList(FileEntry(path: "/Docs old", kind: .uploads, size: 0, itemCount: 0, modified: nil)))
        harness.engine.receive(.fileList(FileEntry(path: "/notes.txt", kind: .file, size: 12, itemCount: 0, modified: nil)))
        harness.engine.receive(.fileListDone(path: "/", available: 0))
        XCTAssertEqual(harness.engine.fileCompletions(for: "DO"),
                       [PathCandidate(name: "Docs", isFolder: true), PathCandidate(name: "Docs old", isFolder: true)])
        XCTAssertEqual(harness.engine.fileCompletions(for: "n"), [PathCandidate(name: "notes.txt", isFolder: false)])
        XCTAssertEqual(harness.engine.fileCompletions(for: "x"), [])
    }

    func testTimeAndDateText() {
        let harness = Harness()
        XCTAssertEqual(harness.engine.timeText(Date(timeIntervalSince1970: 1_700_000_000)), "22:13")
        XCTAssertEqual(harness.engine.dateText(Date(timeIntervalSince1970: 1_700_000_000)), "2023-11-14 22:13")
        XCTAssertEqual(harness.engine.dateText(nil), "unknown date")
    }

    func testBufferKeepsABoundedHistory() {
        let harness = Harness()
        harness.connect()
        for index in 0..<(Buffer.lineLimit + 50) {
            harness.engine.receive(.say(chat: 1, userID: 8, text: "line \(index)"))
        }
        XCTAssertEqual(harness.engine.current.lines.count, Buffer.lineLimit)
        XCTAssertEqual(harness.engine.current.lines.last?.text, "line \(Buffer.lineLimit + 49)")
    }
}
