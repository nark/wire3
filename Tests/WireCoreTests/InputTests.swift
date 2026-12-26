import XCTest
@testable import WireCore

final class KeyParserTests: XCTestCase {
    private func keys(_ text: String) -> [Key] {
        var parser = KeyParser()
        return parser.feed(Array(text.utf8))
    }

    func testPlainTextAndUTF8() {
        XCTAssertEqual(keys("aé日🎉"), [.character("a"), .character("é"), .character("日"), .character("🎉")])
    }

    func testControlKeys() {
        XCTAssertEqual(keys("\r"), [.enter])
        XCTAssertEqual(keys("\t"), [.tab])
        XCTAssertEqual(keys("\u{7F}"), [.backspace])
        XCTAssertEqual(keys("\u{01}\u{05}\u{0B}\u{15}\u{0C}\u{03}"),
                       [.ctrl("a"), .ctrl("e"), .ctrl("k"), .ctrl("u"), .ctrl("l"), .ctrl("c")])
    }

    func testArrowsInNormalAndApplicationMode() {
        XCTAssertEqual(keys("\u{1B}[A\u{1B}[B\u{1B}[C\u{1B}[D"), [.up, .down, .right, .left])
        XCTAssertEqual(keys("\u{1B}OA\u{1B}OB\u{1B}OC\u{1B}OD"), [.up, .down, .right, .left])
    }

    func testHomeAndEndVariants() {
        // xterm and Terminal.app, the Linux console, rxvt, application mode.
        XCTAssertEqual(keys("\u{1B}[H\u{1B}[F"), [.home, .end])
        XCTAssertEqual(keys("\u{1B}[1~\u{1B}[4~"), [.home, .end])
        XCTAssertEqual(keys("\u{1B}[7~\u{1B}[8~"), [.home, .end])
        XCTAssertEqual(keys("\u{1B}OH\u{1B}OF"), [.home, .end])
    }

    func testDeleteAndPageKeys() {
        XCTAssertEqual(keys("\u{1B}[3~\u{1B}[5~\u{1B}[6~"), [.delete, .pageUp, .pageDown])
    }

    func testOptionArrowsOfMacTerminals() {
        // Terminal.app with "Use Option as Meta key", and iTerm2's default: ESC b / ESC f.
        XCTAssertEqual(keys("\u{1B}b\u{1B}f"), [.alt("b"), .alt("f")])
        // xterm-style modifiers: 3 is Alt, 5 is Control.
        XCTAssertEqual(keys("\u{1B}[1;3D\u{1B}[1;3C"), [.wordLeft, .wordRight])
        XCTAssertEqual(keys("\u{1B}[1;5D\u{1B}[1;5C"), [.wordLeft, .wordRight])
        // iTerm2 with Option sending ESC before the arrow.
        XCTAssertEqual(keys("\u{1B}\u{1B}[D\u{1B}\u{1B}[C"), [.wordLeft, .wordRight])
    }

    func testAltDigitAndAltBackspace() {
        XCTAssertEqual(keys("\u{1B}3"), [.alt("3")])
        XCTAssertEqual(keys("\u{1B}\u{7F}"), [.alt("\u{7F}")])
    }

    func testSequenceSplitAcrossReads() {
        var parser = KeyParser()
        XCTAssertEqual(parser.feed([0x1B]), [])
        XCTAssertTrue(parser.hasPending)
        XCTAssertEqual(parser.feed([0x5B]), [])
        XCTAssertEqual(parser.feed([0x41]), [.up])
        XCTAssertFalse(parser.hasPending)
    }

    func testCharacterSplitAcrossReads() {
        var parser = KeyParser()
        let bytes = Array("日".utf8)
        XCTAssertEqual(parser.feed([bytes[0]]), [])
        XCTAssertEqual(parser.feed([bytes[1], bytes[2]]), [.character("日")])
    }

    func testLoneEscapeIsGivenOnFlush() {
        var parser = KeyParser()
        XCTAssertEqual(parser.feed([0x1B]), [])
        XCTAssertEqual(parser.flush(), [.escape])
        XCTAssertEqual(parser.flush(), [])
    }

    func testBracketedPasteMarkers() {
        XCTAssertEqual(keys("\u{1B}[200~ab\u{1B}[201~"), [.pasteStart, .character("a"), .character("b"), .pasteEnd])
    }

    func testUnknownSequencesAndBadBytesAreDropped() {
        XCTAssertEqual(keys("\u{1B}[99~x"), [.character("x")])
        var parser = KeyParser()
        XCTAssertEqual(parser.feed([0xFF, 0x61]), [.character("a")])
    }

    func testEndlessSequenceDoesNotGrowForever() {
        var parser = KeyParser()
        _ = parser.feed([0x1B, 0x5B] + [UInt8](repeating: 0x31, count: 500))
        XCTAssertFalse(parser.hasPending)
    }
}

final class LineEditorTests: XCTestCase {
    private func type(_ text: String, into editor: inout LineEditor) {
        for character in text { _ = editor.handle(.character(character)) }
    }

    func testTypingAndSubmitting() {
        var editor = LineEditor()
        type("hello", into: &editor)
        XCTAssertEqual(editor.text, "hello")
        XCTAssertEqual(editor.cursor, 5)
        XCTAssertEqual(editor.handle(.enter), .submit("hello"))
        XCTAssertEqual(editor.text, "")
        XCTAssertEqual(editor.cursor, 0)
    }

    func testMovingAndInsertingInTheMiddle() {
        var editor = LineEditor()
        type("helo", into: &editor)
        _ = editor.handle(.left)
        _ = editor.handle(.character("l"))
        XCTAssertEqual(editor.text, "hello")
        XCTAssertEqual(editor.cursor, 4)
        _ = editor.handle(.right)
        _ = editor.handle(.right)
        XCTAssertEqual(editor.cursor, 5)
        _ = editor.handle(.home)
        XCTAssertEqual(editor.cursor, 0)
        _ = editor.handle(.left)
        XCTAssertEqual(editor.cursor, 0)
        _ = editor.handle(.end)
        XCTAssertEqual(editor.cursor, 5)
    }

    func testBackspaceAndDelete() {
        var editor = LineEditor()
        type("abc", into: &editor)
        _ = editor.handle(.backspace)
        XCTAssertEqual(editor.text, "ab")
        _ = editor.handle(.home)
        _ = editor.handle(.backspace)
        XCTAssertEqual(editor.text, "ab")
        _ = editor.handle(.delete)
        XCTAssertEqual(editor.text, "b")
        _ = editor.handle(.end)
        _ = editor.handle(.delete)
        XCTAssertEqual(editor.text, "b")
    }

    func testControlKeys() {
        var editor = LineEditor()
        type("one two three", into: &editor)
        _ = editor.handle(.ctrl("a"))
        XCTAssertEqual(editor.cursor, 0)
        _ = editor.handle(.ctrl("e"))
        XCTAssertEqual(editor.cursor, 13)
        _ = editor.handle(.ctrl("w"))
        XCTAssertEqual(editor.text, "one two ")
        for _ in 0..<4 { _ = editor.handle(.left) }
        _ = editor.handle(.ctrl("k"))
        XCTAssertEqual(editor.text, "one ")
        type("x y", into: &editor)
        _ = editor.handle(.left)
        _ = editor.handle(.ctrl("u"))
        XCTAssertEqual(editor.text, "y")
        XCTAssertEqual(editor.cursor, 0)
    }

    func testWordMoves() {
        var editor = LineEditor()
        type("one two  three", into: &editor)
        _ = editor.handle(.wordLeft)
        XCTAssertEqual(editor.cursor, 9)
        _ = editor.handle(.alt("b"))
        XCTAssertEqual(editor.cursor, 4)
        _ = editor.handle(.wordRight)
        XCTAssertEqual(editor.cursor, 7)
        _ = editor.handle(.alt("f"))
        XCTAssertEqual(editor.cursor, 14)
    }

    func testHistoryWalkKeepsTheDraft() {
        var editor = LineEditor()
        for line in ["first", "second"] {
            type(line, into: &editor)
            _ = editor.handle(.enter)
        }
        type("draft", into: &editor)
        _ = editor.handle(.up)
        XCTAssertEqual(editor.text, "second")
        _ = editor.handle(.up)
        XCTAssertEqual(editor.text, "first")
        _ = editor.handle(.up)
        XCTAssertEqual(editor.text, "first")
        _ = editor.handle(.down)
        XCTAssertEqual(editor.text, "second")
        _ = editor.handle(.down)
        XCTAssertEqual(editor.text, "draft")
        _ = editor.handle(.down)
        XCTAssertEqual(editor.text, "draft")
    }

    func testHistorySkipsEmptyLinesAndRepeats() {
        var editor = LineEditor()
        type("same", into: &editor)
        _ = editor.handle(.enter)
        _ = editor.handle(.enter)
        type("same", into: &editor)
        _ = editor.handle(.enter)
        XCTAssertEqual(editor.history, ["same"])
    }

    func testCombiningMarkJoinsItsLetter() {
        var editor = LineEditor()
        _ = editor.handle(.character("e"))
        _ = editor.handle(.character("\u{301}"))
        XCTAssertEqual(editor.characters.count, 1)
        XCTAssertEqual(editor.cursor, 1)
        _ = editor.handle(.backspace)
        XCTAssertEqual(editor.text, "")
    }

    func testUnknownKeysAreIgnored() {
        var editor = LineEditor()
        XCTAssertEqual(editor.handle(.pageUp), .ignored(.pageUp))
        XCTAssertEqual(editor.handle(.ctrl("d")), .ignored(.ctrl("d")))
    }

    func testVisibleShowsShortLinesWhole() {
        var editor = LineEditor()
        type("hello", into: &editor)
        let visible = editor.visible(width: 20)
        XCTAssertEqual(visible.text, "hello")
        XCTAssertEqual(visible.cursorColumn, 5)
    }

    func testVisibleScrollsLongLinesAndKeepsTheCursorInside() {
        var editor = LineEditor()
        type(String(repeating: "abcdefghij", count: 10), into: &editor)
        for width in [5, 10, 20, 40] {
            for _ in 0..<3 {
                let visible = editor.visible(width: width)
                XCTAssertLessThanOrEqual(TextWidth.width(of: visible.text), width, "width \(width)")
                XCTAssertLessThan(visible.cursorColumn, width)
                XCTAssertGreaterThanOrEqual(visible.cursorColumn, 0)
                for _ in 0..<17 { _ = editor.handle(.left) }
            }
            _ = editor.handle(.end)
        }
        _ = editor.handle(.home)
        let atStart = editor.visible(width: 20)
        XCTAssertEqual(atStart.cursorColumn, 0)
        XCTAssertTrue(atStart.text.hasSuffix(">"))
        XCTAssertFalse(atStart.text.hasPrefix("<"))
    }

    func testVisibleWithWideCharacters() {
        var editor = LineEditor()
        type(String(repeating: "日本語", count: 20), into: &editor)
        let visible = editor.visible(width: 21)
        XCTAssertLessThanOrEqual(TextWidth.width(of: visible.text), 21)
        XCTAssertLessThan(visible.cursorColumn, 21)
    }
}

final class CompletionTests: XCTestCase {
    private let nicks = ["Bip", "Ana", "Anatole", "léa"]

    private func tab(_ text: String, cursor: Int? = nil) -> TabResult? {
        Completion.tab(text: text, cursor: cursor ?? text.count, nicks: { NickRule.simple.completion($0, $1, self.nicks) })
    }

    private func complete(_ line: String) -> String? { tab(line)?.text }

    func testSingleMatchAtLineStartGetsAColon() {
        XCTAssertEqual(complete("bi"), "Bip: ")
    }

    func testSingleMatchInsideALineGetsASpace() {
        XCTAssertEqual(complete("hello lé"), "hello léa ")
        XCTAssertEqual(complete("/msg bi"), "/msg Bip ")
    }

    func testSeveralMatchesCompleteTheCommonPart() {
        XCTAssertEqual(complete("a"), "Ana")
        XCTAssertEqual(complete("hello @a"), "hello @Ana")
        XCTAssertEqual(tab("a")?.hint, "Tab: Ana  Anatole")
    }

    func testTabAgainGivesTheNextNicknameInTheOrderOfArrival() throws {
        var editor = LineEditor()
        var result = try XCTUnwrap(tab("hello @"))
        XCTAssertEqual(result.text, "hello @Bip ")
        XCTAssertEqual(result.hint, "Tab 1/4: [Bip]  Ana  Anatole  léa")
        editor.setText(result.text, cursor: result.cursor)
        XCTAssertTrue(result.isStill(in: editor))
        result.next()
        XCTAssertEqual(result.text, "hello @Ana ")
        XCTAssertEqual(result.hint, "Tab 2/4: [Ana]  Anatole  léa")
        (0..<3).forEach { _ in result.next() }
        XCTAssertEqual(result.text, "hello @Bip ", "and round again")
        // Any key ends it.
        editor.setText(result.text, cursor: result.cursor)
        _ = editor.handle(.character("x"))
        XCTAssertFalse(result.isStill(in: editor))
        // What they share was already typed: the first one at once.
        XCTAssertEqual(tab("Ana")?.text, "Ana: ")
        XCTAssertFalse(try XCTUnwrap(tab("bi")).isStill(in: editor), "one nickname: nothing to go through")
    }

    func testTheTextAfterTheCursorStays() throws {
        let result = try XCTUnwrap(tab("hello @bi how are you", cursor: 9))
        XCTAssertEqual(result.text, "hello @Bip how are you")
        XCTAssertEqual(result.cursor, 11)
        let start = try XCTUnwrap(tab("bi hello", cursor: 2))
        XCTAssertEqual(start.text, "Bip: hello")
        XCTAssertEqual(start.cursor, 5)
        XCTAssertEqual(tab("hello @a there", cursor: 8)?.text, "hello @Ana there")
        XCTAssertEqual(tab("hello @a there", cursor: 8)?.cursor, 10)
        XCTAssertEqual(tab("/msg bi hello", cursor: 7)?.text, "/msg Bip hello")
        XCTAssertEqual(tab("@bi")?.text, "@Bip ", "no colon after @")
    }

    func testNothingToComplete() {
        XCTAssertNil(complete(""))
        XCTAssertNil(complete("hello "))
        XCTAssertNil(complete("zz"))
        XCTAssertNil(complete("/zz"))
    }
}

final class TabCompletionTests: XCTestCase {
    private let nicks = ["Ana", "Anatole", "Bip", "Jean Luc", "léa"]
    private let files = [
        PathCandidate(name: "Docs", isFolder: true),
        PathCandidate(name: "Drop Box", isFolder: true),
        PathCandidate(name: "notes.txt", isFolder: false),
        PathCandidate(name: "notes-old.txt", isFolder: false),
        PathCandidate(name: "My File.pdf", isFolder: false),
        PathCandidate(name: "readme.md", isFolder: false)
    ]

    private func complete(_ line: String) -> String? {
        Completion.tab(text: line, cursor: line.count, nicks: { NickRule.simple.completion($0, $1, self.nicks) },
                       paths: { prefix in self.files.filter { $0.name.lowercased().hasPrefix(prefix.lowercased()) } })?.text
    }

    func testACommandNameIsCompletedWithASpace() {
        XCTAssertEqual(complete("/jo"), "/join ")
        XCTAssertEqual(complete("/TRA"), "/transfers ")
        XCTAssertEqual(complete("/next"), "/next ")
    }

    func testSeveralCommandsCompleteWhatTheyShare() {
        XCTAssertEqual(complete("/book"), "/bookmark")
        XCTAssertEqual(complete("/q"), "/qu")
        XCTAssertNil(complete("/bookmark"), "bookmark and bookmarks: nothing to add")
        XCTAssertNil(complete("/re"), "read, reply, reconnect share nothing more")
        XCTAssertNil(complete("/"))
    }

    func testAShortFormBecomesTheFullName() {
        XCTAssertEqual(complete("/ls"), "/files ")
        XCTAssertEqual(complete("/downl"), "/get ")
        XCTAssertNil(complete("/zz"))
    }

    func testEveryCommandNameCompletesToItselfOrFurther() {
        for entry in CommandParser.help {
            let completed = complete("/" + entry.name)
            if let completed {
                XCTAssertEqual(completed, "/" + entry.name + " ", entry.name)
            } else {
                // Only a name that begins another one stays as it is.
                XCTAssertTrue(CommandParser.help.contains { $0.name != entry.name && $0.name.hasPrefix(entry.name) }, entry.name)
            }
        }
    }

    func testTextThatStartsWithTwoSlashesIsNotACommand() {
        XCTAssertNil(complete("//jo"))
        XCTAssertEqual(complete("//hello bi"), "//hello Bip ")
    }

    func testANickArgumentIsCompleted() {
        XCTAssertEqual(complete("/msg bi"), "/msg Bip ")
        XCTAssertEqual(complete("/whois lé"), "/whois léa ")
        XCTAssertEqual(complete("/m an"), "/m Ana")
        XCTAssertNil(complete("/msg "))
        XCTAssertNil(complete("/query zz"))
        XCTAssertEqual(complete("/msg @bi"), "/msg Bip ", "a command takes the nickname alone")
        XCTAssertEqual(complete("/msg @"), "/msg Ana ")
    }

    func testANickWithSpacesIsQuoted() {
        XCTAssertEqual(complete("/msg je"), "/msg \"Jean Luc\" ")
        XCTAssertEqual(complete("/msg \"jean l"), "/msg \"Jean Luc\" ")
        XCTAssertEqual(CommandParser.parse("/msg \"Jean Luc\" hello"), .command(.message(nick: "Jean Luc", text: "hello")))
    }

    func testTheTextOfAMessageCompletesNicksAsElsewhere() {
        XCTAssertEqual(complete("/msg Bip hello lé"), "/msg Bip hello léa ")
        XCTAssertEqual(complete("/me greets bi"), "/me greets Bip ")
        XCTAssertEqual(complete("/msg \"Jean Luc\" hi bi"), "/msg \"Jean Luc\" hi Bip ")
    }

    func testAFileNameIsCompletedAfterAFileCommand() {
        XCTAssertEqual(complete("/get rea"), "/get readme.md ")
        XCTAssertEqual(complete("/info READ"), "/info readme.md ")
        XCTAssertEqual(complete("/download rea"), "/download readme.md ")
        XCTAssertEqual(complete("/get no"), "/get notes")
        XCTAssertEqual(complete("/get notes."), "/get notes.txt ")
        XCTAssertNil(complete("/get zz"))
        XCTAssertNil(complete("/get "))
    }

    func testAFolderKeepsTheCursorAfterItsSlash() {
        XCTAssertEqual(complete("/cd do"), "/cd Docs/")
        XCTAssertEqual(complete("/ls do"), "/ls Docs/")
        XCTAssertNil(complete("/cd Docs/re"), "what is inside another folder is not known without asking the server")
    }

    func testANameWithSpacesIsQuotedWhereQuotesAreUnderstood() {
        XCTAssertEqual(complete("/get my"), "/get \"My File.pdf\" ")
        XCTAssertEqual(complete("/get \"my f"), "/get \"My File.pdf\" ")
        XCTAssertEqual(complete("/cd dr"), "/cd \"Drop Box\" ")
        XCTAssertEqual(complete("/files dr"), "/files Drop Box ")
        XCTAssertEqual(CommandParser.parse("/get \"My File.pdf\" "), .command(.get(remote: "My File.pdf", local: nil)))
        XCTAssertEqual(CommandParser.parse("/cd \"Drop Box\" "), .command(.changeDirectory("Drop Box")))
        XCTAssertEqual(CommandParser.parse("/files Drop Box "), .command(.files("Drop Box")))
    }

    func testTheNameOfATransferIsCompletedAfterCancel() {
        let complete = { (line: String) in
            Completion.tab(text: line, cursor: line.count, nicks: { _, _ in nil },
                           transfers: { prefix in ["big.bin", "My film.mov"].filter { $0.lowercased().hasPrefix(prefix.lowercased()) } })?.text
        }
        XCTAssertEqual(complete("/cancel bi"), "/cancel big.bin ")
        XCTAssertEqual(complete("/cancel my"), "/cancel \"My film.mov\" ")
        XCTAssertNil(complete("/cancel zz"))
        XCTAssertNil(complete("/cancel "))
    }

    func testTheSecondArgumentOfGetIsLeftAlone() {
        XCTAssertNil(complete("/get \"My File.pdf\" re"))
        XCTAssertNil(complete("/get readme.md re"))
    }

    func testOtherCommandsCompleteNothingButNicks() {
        XCTAssertNil(complete("/join pu"))
        XCTAssertEqual(complete("/topic welcome bi"), "/topic welcome Bip ")
        XCTAssertNil(complete("/nosuch bi"))
        XCTAssertNil(complete("/search bi"))
    }
}

/// What the console of Windows gives, on every system.
final class ConsoleInputTests: XCTestCase {
    private func keys(_ events: [ConsoleKeyEvent]) -> [Key] {
        var decoder = ConsoleInputDecoder()
        var parser = KeyParser()
        return parser.feed(events.flatMap { decoder.feed($0) }) + parser.flush()
    }

    /// Each unit as the console gives it: the key goes down, then up.
    private func typed(_ text: String) -> [ConsoleKeyEvent] {
        text.utf16.flatMap { [ConsoleKeyEvent(isDown: true, unit: $0), ConsoleKeyEvent(isDown: false, unit: $0)] }
    }

    func testTextComesOnceAndWhole() {
        // The last one is made of two UTF-16 units, each in events of its own.
        XCTAssertEqual(keys(typed("a@é€日🙂")), ["a", "@", "é", "€", "日", "🙂"].map { Key.character($0) })
    }

    func testSequencesOfTheTerminalAreKeys() {
        XCTAssertEqual(keys(typed("\u{1B}[A\u{1B}[1;5D\u{1B}[5~\u{1B}[H")), [.up, .wordLeft, .pageUp, .home])
        XCTAssertEqual(keys(typed("\u{1B}1\u{7F}\u{3}\r")), [.alt("1"), .backspace, .ctrl("c"), .enter])
        XCTAssertEqual(keys(typed("\u{1B}[200~a\r\u{1B}[201~")), [.pasteStart, .character("a"), .enter, .pasteEnd])
        XCTAssertEqual(keys(typed("\u{1B}")), [.escape])
    }

    func testKeysWithoutTextGiveNothing() {
        XCTAssertEqual(keys([ConsoleKeyEvent(isDown: true, unit: 0, virtualKey: 0x10), ConsoleKeyEvent(isDown: false, unit: 0, virtualKey: 0x10),
                             ConsoleKeyEvent(isDown: true, unit: 0, virtualKey: 0x12), ConsoleKeyEvent(isDown: false, unit: 0, virtualKey: 0x12)]), [])
    }

    func testAltAndDigitsOfTheKeypadGiveTheirCharacterOnRelease() {
        XCTAssertEqual(keys([ConsoleKeyEvent(isDown: true, unit: 0, virtualKey: 0x12), ConsoleKeyEvent(isDown: false, unit: 0xE9, virtualKey: 0x12)]),
                       [.character("é")])
    }

    func testAKeyHeldDownRepeats() {
        XCTAssertEqual(keys([ConsoleKeyEvent(isDown: true, unit: 0x61, repeatCount: 3)]), Array(repeating: .character("a"), count: 3))
        XCTAssertEqual(keys([ConsoleKeyEvent(isDown: true, unit: 0x61, repeatCount: 0)]), [.character("a")])
    }

    func testHalvesOfCharactersAreDropped() {
        XCTAssertEqual(keys([ConsoleKeyEvent(isDown: true, unit: 0xDE42), ConsoleKeyEvent(isDown: true, unit: 0xD83D),
                             ConsoleKeyEvent(isDown: true, unit: 0x61)]), [.character("a")])
    }
}
