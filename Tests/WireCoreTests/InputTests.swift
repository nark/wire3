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
    private let nicks = ["Ana", "Anatole", "Bip", "léa"]

    private func complete(_ line: String) -> String? {
        Completion.complete(line: line) { prefix in
            nicks.filter { $0.lowercased().hasPrefix(prefix.lowercased()) }
        }
    }

    func testSingleMatchAtLineStartGetsAColon() {
        XCTAssertEqual(complete("bi"), "Bip: ")
    }

    func testSingleMatchInsideALineGetsASpace() {
        XCTAssertEqual(complete("hello lé"), "hello léa ")
        XCTAssertEqual(complete("/msg bi"), "/msg Bip ")
    }

    func testSeveralMatchesCompleteTheCommonPart() {
        XCTAssertEqual(complete("a"), "Ana")
        XCTAssertNil(complete("Ana"))
    }

    func testNothingToComplete() {
        XCTAssertNil(complete(""))
        XCTAssertNil(complete("hello "))
        XCTAssertNil(complete("zz"))
        XCTAssertNil(complete("/jo"))
    }
}
