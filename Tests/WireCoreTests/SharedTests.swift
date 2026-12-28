import XCTest
import WiredSwift
@testable import WireCore

extension LinkRule {
    /// The same as wire's own (Sources/wire/SharedLinkRule.swift), which lives where the engine cannot see it.
    static let wired = LinkRule(pieces: { message in
        WiredLink.pieces(of: message).map { piece in
            switch piece {
            case .text(let text): return .text(text)
            case let .shared(title, link):
                guard link.server == nil else { return .text(WiredLink.line(title: title, link: link)) }
                return .shared(title: title, link: SharedLink(link))
            }
        }
    }, parse: { text in
        WiredLink(text).map { (SharedLink($0.onItsServer), $0.server) }
    }, make: { target, server in
        SharedLink(WiredLink(WiredLink.Target(target), server: server))
    }, line: { title, link in
        WiredLink.line(title: title, link: WiredLink(WiredLink.Target(link.target)))
    })
}

extension SharedLink {
    init(_ link: WiredLink) {
        switch link.target {
        case let .thread(board, thread, post): self.init(.thread(board: board, thread: thread, post: post), string: link.string)
        case let .file(path): self.init(.file(path: path), string: link.string)
        }
    }
}

extension WiredLink.Target {
    init(_ target: SharedLink.Target) {
        switch target {
        case let .thread(board, thread, post):
            let board = board.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }.flatMap { $0.isEmpty ? nil : $0 }
            self = .thread(board: board, thread: thread.uppercased(), post: post?.uppercased())
        case let .file(path):
            self = .file(path: path)
        }
    }
}

final class SharedTests: XCTestCase {
    static let threadID = "1F2E3D4C-0000-4000-8000-000000000001"
    static let postID = "9A8B7C6D-0000-4000-8000-000000000002"
    static let threadLink = "wired3:///?board=News&thread=\(threadID)"

    private func connected(loads: Bool = false) -> Harness {
        let harness = Harness()
        harness.engine.linkRule = .wired
        harness.engine.linkServer = "chat.example.org:4872"
        harness.engine.loadsPages = loads
        harness.connect()
        return harness
    }

    private func rows(_ harness: Harness, width: Int = 80, height: Int = 12) -> [String] {
        let buffer = harness.engine.current
        return Layout.render(ScreenContent(title: "t", lines: buffer.lines, timeText: { $0.time.map(harness.engine.timeText) },
                                           scroll: buffer.scroll, fromTop: buffer.fromTop, reveal: buffer.reveal),
                             width: width, height: height).grid.textRows()
    }

    // MARK: The shared rule

    /// Every case of the file all the clients pass, through the library wire is built with.
    func testTheSharedRuleOfLinks() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "links", withExtension: "json", subdirectory: "Fixtures"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let links = try XCTUnwrap(cases["links"] as? [[String: Any]])
        XCTAssertFalse(links.isEmpty)
        for entry in links {
            let text = try XCTUnwrap(entry["text"] as? String)
            let parsed = LinkRule.wired.parse(text)
            guard let target = entry["target"] as? [String: Any] else {
                XCTAssertNil(parsed, text)
                continue
            }
            let found = try XCTUnwrap(parsed, text)
            XCTAssertEqual(found.server, entry["server"] as? String, text)
            if let path = target["path"] as? String {
                XCTAssertEqual(found.link.target, .file(path: path), text)
            } else {
                XCTAssertEqual(found.link.target, .thread(board: target["board"] as? String, thread: try XCTUnwrap(target["thread"] as? String),
                                                          post: target["post"] as? String), text)
            }
            XCTAssertEqual(LinkRule.wired.make(found.link.target, found.server).string, entry["string"] as? String, text)
        }
        for entry in try XCTUnwrap(cases["lines"] as? [[String: Any]]) {
            let link = try XCTUnwrap(LinkRule.wired.parse(try XCTUnwrap(entry["link"] as? String))).link
            XCTAssertEqual(LinkRule.wired.line(entry["title"] as? String, link), entry["line"] as? String)
        }
        for entry in try XCTUnwrap(cases["pieces"] as? [[String: Any]]) {
            let message = try XCTUnwrap(entry["message"] as? String)
            let expected = try XCTUnwrap(entry["pieces"] as? [[String: Any]])
            let pieces = WiredLink.pieces(of: message)
            XCTAssertEqual(pieces.count, expected.count, message)
            for (piece, wanted) in zip(pieces, expected) {
                switch piece {
                case .text(let text): XCTAssertEqual(text, wanted["text"] as? String, message)
                case let .shared(title, link):
                    XCTAssertEqual(title, wanted["title"] as? String, message)
                    XCTAssertEqual(link.string, wanted["link"] as? String, message)
                }
            }
        }
    }

    // MARK: Showing

    func testASharedThreadIsABlockOnScreenAndTheSaidLineInBatch() {
        let harness = connected()
        harness.engine.receive(.say(chat: 1, userID: 8, text: "have a look\nPlans — \(SharedTests.threadLink)"))
        XCTAssertEqual(harness.printed, ["[#Public Chat] <Ana> have a look",
                                         "[#Public Chat] <Ana> Plans — \(SharedTests.threadLink)",
                                         "[#Public Chat] => 1 thread \(SharedTests.threadLink)"])
        XCTAssertEqual(harness.requests, [], "a script gets what it asks for")
        let shown = rows(harness)
        XCTAssertTrue(shown.contains { $0.hasPrefix("08:00 <Ana> [1] thread: Plans") }, "\(shown)")
        XCTAssertTrue(shown.contains { $0.hasPrefix(String(repeating: " ", count: 16) + "News · /open 1") }, "\(shown)")
        XCTAssertFalse(shown.contains { $0.contains("wired3://") })
    }

    func testWhatTheServerSaysFillsTheBlock() {
        let harness = connected(loads: true)
        harness.engine.receive(.say(chat: 1, userID: 8, text: "Plans — \(SharedTests.threadLink)"))
        harness.engine.receive(.privateMessage(userID: 9, text: "wired3:///Docs/Annual%20report.pdf"))
        XCTAssertEqual(harness.requests, [.resolveShared(1, .thread(board: "News", thread: SharedTests.threadID, post: nil)),
                                          .resolveShared(2, .file(path: "/Docs/Annual report.pdf"))])
        harness.engine.receive(.sharedResolved(1, .thread(subject: "Plans", nick: "Ada", date: Date(timeIntervalSince1970: 1_800_000_000), replies: 3)))
        var shown = rows(harness)
        XCTAssertTrue(shown.contains { $0.contains("News · Thread by Ada · 2027-01-15 08:00 · 3 replies · /open 1") }, "\(shown)")

        harness.engine.receive(.sharedResolved(2, .file(size: 1_500_000)))
        harness.type("/query Bip")
        shown = rows(harness)
        XCTAssertTrue(shown.contains { $0.contains("<Bip> [2] file: Annual report.pdf") }, "\(shown)")
        XCTAssertTrue(shown.contains { $0.contains("1.5 MB · /Docs · /open 2, /open 2 get") }, "\(shown)")

        harness.engine.receive(.sharedResolved(2, .notAllowed))
        XCTAssertTrue(rows(harness).contains { $0.contains("Content not available: You are not allowed to see this file.") })
        harness.engine.receive(.sharedResolved(2, .gone))
        XCTAssertTrue(rows(harness).contains { $0.contains("This file no longer exists") })
        harness.engine.receive(.sharedResolved(2, .folder(items: 4)))
        XCTAssertTrue(rows(harness).contains { $0.contains("[2] folder: Annual report.pdf") })
    }

    func testTheSameLinkKeepsItsNumberAndALinkInASentenceOrToAnotherServerStaysText() {
        let harness = connected()
        harness.engine.receive(.say(chat: 1, userID: 8, text: SharedTests.threadLink))
        harness.engine.receive(.say(chat: 1, userID: 9, text: "Plans — \(SharedTests.threadLink)"))
        harness.engine.receive(.say(chat: 1, userID: 9, text: "see \(SharedTests.threadLink) there"))
        harness.engine.receive(.say(chat: 1, userID: 9, text: "wired3://elsewhere.org/Docs/a.txt"))
        XCTAssertEqual(harness.printed.filter { $0.contains("=>") }, ["[#Public Chat] => 1 thread \(SharedTests.threadLink)",
                                                                       "[#Public Chat] => 1 thread \(SharedTests.threadLink)"])
        XCTAssertEqual(harness.printed.last, "[#Public Chat] <Bip> wired3://elsewhere.org/Docs/a.txt")
    }

    // MARK: Chat

    private func readThread(_ harness: Harness) {
        harness.type("/threads News")
        harness.engine.receive(.threadList(ThreadSummary(id: SharedTests.threadID, board: "News", subject: "Plans\nfor 2027", nick: "Ada")))
        harness.engine.receive(.threadListDone)
        harness.type("/read 1")
        harness.engine.receive(.thread(id: SharedTests.threadID, text: "Hello"))
        harness.engine.receive(.post(thread: SharedTests.threadID, Post(id: SharedTests.postID, nick: "Bip", text: "A reply")))
        harness.engine.receive(.postListDone(thread: SharedTests.threadID))
        harness.requests.removeAll()
        harness.printed.removeAll()
    }

    func testChatAboutTheThreadReadSaysItInTheLastChat() {
        let harness = connected()
        readThread(harness)
        harness.type("/chat")
        XCTAssertEqual(harness.requests, [.say(chat: 1, text: "Plans for 2027 — \(SharedTests.threadLink)")])
        XCTAssertEqual(harness.engine.current.kind, .chat(1), "the chat is shown")

        harness.type("/win boards")
        harness.requests.removeAll()
        harness.type("/chat 2 | what do you think?")
        XCTAssertEqual(harness.requests, [.say(chat: 1, text: "what do you think?\nPlans for 2027 — \(SharedTests.threadLink)&post=\(SharedTests.postID)")])
    }

    func testChatAboutGoesToAPersonOrARoom() {
        let harness = connected()
        readThread(harness)
        harness.type("/chat | @Ana | look")
        XCTAssertEqual(harness.requests, [.privateMessage(userID: 8, text: "look\nPlans for 2027 — \(SharedTests.threadLink)")])
        XCTAssertEqual(harness.engine.current.kind, .conversation("Ana"))
        XCTAssertEqual(harness.printed, ["[@Ana] <me> look", "[@Ana] <me> Plans for 2027 — \(SharedTests.threadLink)",
                                         "[@Ana] => 1 thread \(SharedTests.threadLink)"])

        harness.type("/win boards")
        harness.requests.removeAll()
        harness.type("/chat | #Back Room")
        XCTAssertEqual(harness.requests, [])
        XCTAssertEqual(harness.lastPrinted, "[boards] !! You are not in a room called \"Back Room\". /join it first.")
        harness.type("/chat 1 || @Ana what now?")
        XCTAssertEqual(harness.requests, [.privateMessage(userID: 8, text: "@Ana what now?\nPlans for 2027 — \(SharedTests.threadLink)")],
                       "the conversation shown last is where it goes")
        XCTAssertEqual(harness.engine.current.kind, .conversation("Ana"))
    }

    func testChatAboutAFileOrAFolderAndItsLink() {
        let harness = connected()
        harness.type("/files /Docs")
        harness.engine.receive(.fileList(FileEntry(path: "/Docs/Old", kind: .directory)))
        harness.engine.receive(.fileList(FileEntry(path: "/Docs/a+b.txt", kind: .file, size: 10)))
        harness.engine.receive(.fileListDone(path: "/Docs", available: 0))
        harness.requests.removeAll()
        harness.type("/link 1")
        XCTAssertEqual(harness.lastPrinted, "[files] -- wired3://chat.example.org:4872/Docs/a%2Bb.txt")
        harness.type("/link")
        XCTAssertEqual(harness.lastPrinted, "[files] -- wired3://chat.example.org:4872/Docs")
        harness.type("/chat 2 | #Public Chat")
        XCTAssertEqual(harness.requests, [.say(chat: 1, text: "Old — wired3:///Docs/Old")])
        harness.requests.removeAll()
        harness.type("/chat /Docs/a+b.txt | nice")
        XCTAssertEqual(harness.requests, [.say(chat: 1, text: "nice\na+b.txt — wired3:///Docs/a%2Bb.txt")])
        harness.type("/chat")
        XCTAssertTrue(harness.lastPrinted.contains("!! Say what"), harness.lastPrinted)
    }

    // MARK: Open

    func testOpeningASharedPostShowsItsThread() {
        let harness = connected()
        harness.engine.receive(.say(chat: 1, userID: 8, text: "Plans — \(SharedTests.threadLink)&post=\(SharedTests.postID)"))
        harness.engine.openNewestShared()
        XCTAssertEqual(harness.engine.current.kind, .boards)
        XCTAssertEqual(harness.requests, [.getThreads(board: "News")])
        harness.engine.receive(.threadList(ThreadSummary(id: SharedTests.threadID, board: "News", subject: "Plans", nick: "Ada")))
        harness.engine.receive(.threadListDone)
        XCTAssertEqual(harness.requests.last, .getThread(id: SharedTests.threadID))
        harness.engine.receive(.thread(id: SharedTests.threadID, text: "Hello"))
        var posts = (0..<30).map { Post(id: UUID().uuidString, nick: "Ana", text: "post \($0)") }
        posts.append(Post(id: SharedTests.postID, nick: "Bip", text: "the one"))
        for post in posts { harness.engine.receive(.post(thread: SharedTests.threadID, post)) }
        harness.engine.receive(.postListDone(thread: SharedTests.threadID))
        XCTAssertTrue(rows(harness).contains { $0.contains("the one") }, "the post shared is on screen")

        harness.requests.removeAll()
        harness.type("/open 1 get")
        XCTAssertEqual(harness.lastPrinted, "[boards] !! Only a file can be downloaded.")
        harness.type("/open 2")
        XCTAssertEqual(harness.lastPrinted, "[boards] !! Nothing shared has the number 2.")
    }

    func testOpeningASharedThreadThatIsGone() {
        let harness = connected()
        harness.type("/open \(SharedTests.threadLink)")
        harness.engine.receive(.threadListDone)
        XCTAssertEqual(harness.lastPrinted, "[boards] !! This post no longer exists.")
        harness.type("/open wired3://elsewhere.org/Docs/a.txt")
        XCTAssertEqual(harness.lastPrinted, "[boards] !! This link is for another server, elsewhere.org.")
    }

    func testOpeningASharedFilePointsItOutInItsFolder() {
        let harness = connected()
        harness.engine.receive(.say(chat: 1, userID: 8, text: "wired3:///Docs/b.txt"))
        harness.requests.removeAll()
        harness.type("/open 1")
        XCTAssertEqual(harness.requests, [.listDirectory("/Docs")])
        harness.engine.receive(.fileList(FileEntry(path: "/Docs/a.txt", kind: .file)))
        harness.engine.receive(.fileList(FileEntry(path: "/Docs/b.txt", kind: .file, size: 3)))
        harness.engine.receive(.fileListDone(path: "/Docs", available: 0))
        XCTAssertEqual(harness.lastPrinted, "[files] -- b.txt is number 2: /get 2 downloads it.")
        harness.requests.removeAll()
        harness.type("/open 1 get")
        XCTAssertEqual(harness.requests, [.download(remote: "/Docs/b.txt", local: nil, size: nil)])

        harness.engine.receive(.sharedResolved(1, .folder(items: 2)))
        harness.requests.removeAll()
        harness.type("/open 1")
        XCTAssertEqual(harness.requests, [.listDirectory("/Docs/b.txt")], "a folder is opened")
    }

    func testCommands() {
        XCTAssertEqual(CommandParser.parse("/chat"), .command(.chatAbout(item: nil, place: nil, comment: nil)))
        XCTAssertEqual(CommandParser.parse("/chat 3 | look"), .command(.chatAbout(item: "3", place: nil, comment: "look")))
        XCTAssertEqual(CommandParser.parse("/chat 3 | @Ana"), .command(.chatAbout(item: "3", place: "@Ana", comment: nil)))
        XCTAssertEqual(CommandParser.parse("/chat /a b.txt | #Back Room | look | here"),
                       .command(.chatAbout(item: "/a b.txt", place: "#Back Room", comment: "look | here")))
        XCTAssertEqual(CommandParser.parse("/chat 3 || @Ana look"), .command(.chatAbout(item: "3", place: nil, comment: "@Ana look")))
        XCTAssertEqual(CommandParser.parse("/link"), .command(.link(nil)))
        XCTAssertEqual(CommandParser.parse("/open"), .command(.open(nil, download: false)))
        XCTAssertEqual(CommandParser.parse("/open 2 get"), .command(.open("2", download: true)))
        XCTAssertEqual(CommandParser.parse("/open get"), .command(.open(nil, download: true)))
        XCTAssertEqual(CommandParser.parse("/open 2 now"), .invalid("Usage: /open [number or link] [get]"))
    }
}
