import XCTest
@testable import WireCore

extension NickRule {
    /// Stands for the rule of the library, which these tests do without: whole words between spaces, without
    /// regard to case. The real one is tested where it lives, case by case, by `mentions.json`.
    static let simple = NickRule(names: { nick, text, others in
        let longer = others.contains { $0.count > nick.count && $0.lowercased().contains(nick.lowercased()) && text.lowercased().contains($0.lowercased()) }
        return !longer && text.lowercased().split(whereSeparator: { " @:,.!?\n".contains($0) }).contains { $0 == nick.lowercased() }
    }, completion: { text, cursor, nicks in
        let line = Array(text.prefix(cursor))
        let at = line.lastIndex(of: "@")
        let start = at ?? (line.lastIndex(of: " ").map { $0 + 1 } ?? 0)
        let typed = String(line[(at.map { $0 + 1 } ?? start)...])
        let found = nicks.filter { $0.lowercased().hasPrefix(typed.lowercased()) }
        guard start < cursor, !found.isEmpty, found != [typed] else { return nil }
        return NickCompletion(start: start, hasAt: at != nil, nicks: found) { nick in
            let head = String(line[..<start]) + (at == nil ? "" : "@") + nick + " "
            let rest = String(text.dropFirst(cursor))
            return (head + (rest.first == " " ? String(rest.dropFirst()) : rest), head.count)
        }
    })
}

final class MentionTests: XCTestCase {
    private func connected() -> Harness {
        let harness = Harness()
        harness.engine.nickRule = .simple
        harness.engine.onMention = { buffer, nick, text in harness.printed.append("[\(buffer.label)] @@ <\(nick)> \(text)") }
        harness.connect()
        return harness
    }

    private func screen(_ harness: Harness, width: Int = 60, height: Int = 12) -> ScreenLayout {
        let buffer = harness.engine.current
        let layout = Layout.render(ScreenContent(title: "t", lines: buffer.lines, scroll: buffer.scroll, fromTop: buffer.fromTop,
                                                 reveal: buffer.reveal), width: width, height: height)
        buffer.scroll = layout.scroll
        buffer.reveal = nil
        return layout
    }

    func testALineThatNamesTheUserStandsOutAndIsToldAside() {
        let harness = connected()
        harness.engine.receive(.say(chat: 1, userID: 8, text: "hello Me"))
        harness.engine.receive(.action(chat: 1, userID: 9, text: "looks at me"))
        XCTAssertEqual(harness.printed, ["[#Public Chat] <Ana> hello Me", "[#Public Chat] @@ <Ana> hello Me",
                                         "[#Public Chat] * Bip looks at me", "[#Public Chat] @@ <Bip> looks at me"],
                       "the line itself is what it has always been")
        let rows = screen(harness).grid.textRows()
        XCTAssertTrue(rows.contains { $0.hasPrefix("@ <Ana> hello Me") }, "a sign, not only a colour: \(rows)")
        XCTAssertTrue(rows.contains { $0.hasPrefix("@ * Bip looks at me") })
    }

    func testAMessageOfSeveralLinesIsOneMention() {
        let harness = connected()
        harness.engine.receive(.say(chat: 1, userID: 8, text: "well\nme?", files: ["me.txt"]))
        XCTAssertEqual(harness.printed, ["[#Public Chat] <Ana> well", "[#Public Chat] <Ana> me?",
                                         "[#Public Chat] <Ana> [attached file: me.txt]", "[#Public Chat] @@ <Ana> well me?"])
        XCTAssertEqual(harness.engine.unseenMentionCount, 1)
    }

    func testWhatDoesNotNameTheUser() {
        let harness = connected()
        harness.engine.receive(.userJoin(chat: 1, User(id: 20, nick: "ME")))
        harness.engine.receive(.userJoin(chat: 1, User(id: 21, nick: "me too")))
        harness.engine.receive(.say(chat: 1, userID: 7, text: "it is me"))
        harness.engine.receive(.say(chat: 1, userID: 20, text: "me again, from another device"))
        harness.engine.receive(.say(chat: 1, userID: 8, text: "hello me too"))
        harness.engine.receive(.say(chat: 1, userID: 8, text: "a file", files: ["me"]))
        harness.engine.receive(.privateMessage(userID: 8, text: "me"))
        XCTAssertEqual(harness.engine.unseenMentionCount, 0)
        XCTAssertFalse(harness.printed.contains { $0.contains("@@") })
    }

    func testTheRoomKeepsItsMarkUntilTheMessageIsOnScreen() {
        let harness = connected()
        harness.type("/join Back Room")
        harness.engine.receive(.userList(chat: 2, User(id: 8, nick: "Ana")))
        harness.type("/win server")
        harness.engine.receive(.say(chat: 2, userID: 8, text: "are you there me?"))
        for index in 0..<30 { harness.engine.receive(.say(chat: 2, userID: 8, text: "line \(index)")) }
        XCTAssertTrue(harness.engine.tabsText.contains("#Back Room(31,@1)"), harness.engine.tabsText)
        harness.printed.removeAll()
        harness.type("/rooms")
        XCTAssertEqual(harness.engine.current.lines.filter { $0.names }.map { $0.text }, ["  2  Back Room  (joined)"])

        // The view is shown at its end: the message is above.
        harness.type("/win back room")
        XCTAssertFalse(harness.engine.see(mentions: screen(harness).mentions))
        XCTAssertTrue(harness.engine.tabsText.contains("#Back Room(@1)"), harness.engine.tabsText)
        harness.type("/mention")
        let layout = screen(harness)
        XCTAssertTrue(layout.grid.textRows().contains { $0.contains("are you there me?") })
        XCTAssertEqual(layout.mentions.count, 1)
        XCTAssertEqual(harness.engine.unseenMentionCount, 0)
        XCTAssertGreaterThan(layout.scroll, 0)
        harness.type("/mention")
        XCTAssertEqual(harness.lastPrinted, "[#Back Room] -- Nothing names you that you have not seen.")
    }

    func testAMentionOnScreenIsSeenAtOnceAndOneScrolledAwayIsNot() {
        let harness = connected()
        for index in 0..<30 { harness.engine.receive(.say(chat: 1, userID: 8, text: "line \(index)")) }
        harness.engine.receive(.say(chat: 1, userID: 8, text: "me!"))
        XCTAssertTrue(harness.engine.see(mentions: screen(harness).mentions))
        XCTAssertEqual(harness.engine.unseenMentionCount, 0)
        harness.engine.scroll(by: 15)
        harness.engine.receive(.say(chat: 1, userID: 8, text: "me?"))
        XCTAssertFalse(harness.engine.see(mentions: screen(harness).mentions))
        XCTAssertTrue(harness.engine.tabsText.contains("[2:#Public Chat(@1)]"), harness.engine.tabsText)
    }

    func testMentionsAreGoneToTheOldestFirst() {
        let harness = connected()
        harness.type("/join 2")
        harness.engine.receive(.say(chat: 2, userID: 8, text: "me first"))
        harness.engine.receive(.say(chat: 1, userID: 8, text: "me second"))
        harness.engine.receive(.say(chat: 2, userID: 8, text: "me third"))
        harness.type("/win server")
        var seen: [Buffer.Kind] = []
        for _ in 0..<3 {
            harness.type("/mention")
            seen.append(harness.engine.current.kind)
        }
        XCTAssertEqual(seen, [.chat(2), .chat(1), .chat(2)])
        XCTAssertEqual(harness.engine.unseenMentionCount, 0)
    }

    func testLinesThatAreGoneTakeTheirMentionsWithThem() {
        let harness = connected()
        harness.type("/join 2")
        harness.engine.receive(.say(chat: 2, userID: 8, text: "me"))
        harness.engine.receive(.say(chat: 1, userID: 8, text: "me"))
        harness.type("/clear")
        XCTAssertEqual(harness.engine.unseenMentionCount, 1)
        for index in 0...Buffer.lineLimit { harness.engine.receive(.say(chat: 1, userID: 8, text: "\(index)")) }
        XCTAssertEqual(harness.engine.unseenMentionCount, 0)
        harness.engine.receive(.say(chat: 2, userID: 8, text: "me"))
        harness.type("/leave")
        XCTAssertEqual(harness.engine.unseenMentionCount, 0)
        for _ in 0..<(Engine.mentionLimit + 50) { harness.engine.receive(.say(chat: 1, userID: 8, text: "me")) }
        XCTAssertEqual(harness.engine.unseenMentionCount, Engine.mentionLimit)
    }

    // MARK: Boards

    func testANewThreadThatNamesTheUserIsMarkedAndOpened() {
        let harness = connected()
        harness.engine.receive(.threadAdded(Harness.thread, text: "me, what do you think?"))
        XCTAssertEqual(harness.printed, ["[boards] -- New thread in News: \"Plans\" by Ada.",
                                         "[boards] @@ <Ada> Plans | me, what do you think?"])
        XCTAssertTrue(harness.engine.tabsText.contains("boards(@1)"), harness.engine.tabsText)
        harness.type("/mention")
        XCTAssertEqual(harness.requests, [.getThread(id: "T1")])
        harness.receiveThread(text: "me, what do you think?")
        XCTAssertEqual(harness.engine.current.kind, .boards)
        XCTAssertEqual(harness.engine.current.lines.filter { $0.names }.map { $0.text }, ["1  Ada, unknown date"])
        XCTAssertNotNil(harness.engine.current.reveal)
        XCTAssertEqual(harness.engine.unseenMentionCount, 0)
    }

    func testAReplyThatNamesTheUserLeadsToItsPost() {
        let harness = connected()
        harness.engine.receive(.threadChanged(thread: "T1", board: "News", subject: "Plans", replies: 21, nick: "Bip", text: "> me\nask me"))
        harness.engine.receive(.threadChanged(thread: "T2", board: "News", subject: "Other", replies: 1, nick: "Bip", text: "> me\nyes"))
        harness.engine.receive(.threadChanged(thread: "T2", board: "News", subject: "Other", replies: 1, nick: "Bip", text: "me", isOwn: true))
        XCTAssertEqual(harness.engine.unseenMentionCount, 1, "neither what is quoted, nor what one writes")
        // The mark is on the board, then on the thread.
        harness.type("/boards")
        harness.engine.receive(.boardList(Board(name: "News")))
        harness.engine.receive(.boardList(Board(name: "Quiet")))
        harness.engine.receive(.boardListDone)
        XCTAssertEqual(harness.engine.current.lines.filter { $0.names }.map { $0.text }, ["   1  News"])
        XCTAssertTrue(screen(harness).grid.textRows().contains { $0.hasPrefix("@  1  News") })
        harness.requests.removeAll()

        harness.type("/mention")
        XCTAssertEqual(harness.requests, [.getThreads(board: "News")], "the reply says too little to open its thread")
        harness.engine.receive(.threadList(Harness.thread))
        harness.engine.receive(.threadListDone)
        XCTAssertEqual(harness.requests.last, .getThread(id: "T1"))
        var posts = (0..<20).map { Post(nick: "Ana", text: $0 == 3 ? "me, long ago" : "post \($0)") }
        posts.append(Post(nick: "Bip", text: "ask me"))
        posts += (0..<20).map { Post(nick: "Ana", text: "later \($0)") }
        harness.receiveThread(posts: posts)
        let rows = screen(harness, height: 14).grid.textRows()
        XCTAssertTrue(rows.contains { $0.contains("ask me") }, "\(rows)")
        XCTAssertTrue(rows.contains { $0.hasPrefix("@ == 22  Bip") }, "\(rows)")
        XCTAssertFalse(rows.contains { $0.contains("long ago") })
    }

    func testAReplyInTheThreadOnScreenKeepsThePlaceAndTheMarkUntilSeen() {
        let harness = connected()
        let posts = (0..<20).map { Post(nick: "Ana", text: "post \($0)") }
        harness.openThread(posts: posts)
        harness.engine.scroll(by: -10)
        XCTAssertEqual(screen(harness).scroll, 10)
        harness.engine.receive(.threadChanged(thread: "T1", board: "News", subject: "Plans", replies: 21, nick: "Bip", text: "me"))
        harness.receiveThread(posts: posts + [Post(nick: "Bip", text: "me")])
        XCTAssertFalse(harness.engine.see(mentions: screen(harness).mentions))
        XCTAssertEqual(harness.engine.current.scroll, 10, "the reader stays where they are")
        XCTAssertEqual(harness.engine.unseenMentionCount, 1)
        // Another one arrives: the first is still to be seen.
        harness.engine.receive(.threadChanged(thread: "T1", board: "News", subject: "Plans", replies: 22, nick: "Ana", text: "ok"))
        harness.receiveThread(posts: posts + [Post(nick: "Bip", text: "me"), Post(nick: "Ana", text: "ok")])
        XCTAssertEqual(harness.engine.unseenMentionCount, 1)
        harness.type("/mention")
        XCTAssertTrue(screen(harness).grid.textRows().contains { $0.hasPrefix("@ == 22  Bip") })
    }

    func testAThreadLeftOpenIsSeenWhenTheBoardsAreShownAgain() {
        let harness = connected()
        harness.openThread()
        harness.type("/win 2")
        harness.engine.receive(.threadChanged(thread: "T1", board: "News", subject: "Plans", replies: 1, nick: "Bip", text: "me"))
        harness.receiveThread(posts: [Post(nick: "Bip", text: "me")])
        XCTAssertEqual(harness.engine.unseenMentionCount, 1)
        harness.type("/win boards")
        XCTAssertEqual(harness.engine.unseenMentionCount, 0)
    }

    func testAThreadThatIsGoneSaysSo() {
        let harness = connected()
        harness.engine.receive(.threadChanged(thread: "T9", board: "News", subject: "Gone", replies: 1, nick: "Bip", text: "me"))
        harness.type("/mention")
        harness.engine.receive(.threadListDone)
        XCTAssertTrue(harness.printed.contains("[boards] !! The thread that names you is not on this board any more."), "\(harness.printed)")
    }
}
