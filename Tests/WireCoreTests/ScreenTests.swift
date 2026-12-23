import XCTest
@testable import WireCore

final class GridTests: XCTestCase {
    func testPutAndText() {
        var grid = Grid(width: 10, height: 2)
        XCTAssertEqual(grid.put("hello", row: 0, column: 2), 7)
        XCTAssertEqual(grid.text(row: 0), "  hello   ")
        XCTAssertEqual(grid.text(row: 1), "          ")
    }

    func testWideCharactersTakeTwoCells() {
        var grid = Grid(width: 6, height: 1)
        XCTAssertEqual(grid.put("日本", row: 0, column: 0), 4)
        XCTAssertTrue(grid[0, 1].continuation)
        XCTAssertEqual(grid.text(row: 0), "日本  ")
        XCTAssertEqual(TextWidth.width(of: grid.text(row: 0)), 6)
    }

    func testAWideCharacterIsNeverCutAtTheEdge() {
        var grid = Grid(width: 5, height: 1)
        grid.put("日本語", row: 0, column: 0)
        XCTAssertEqual(grid.text(row: 0), "日本 ")
    }

    func testMaxWidthAndBounds() {
        var grid = Grid(width: 10, height: 1)
        grid.put("abcdefgh", row: 0, column: 1, maxWidth: 3)
        XCTAssertEqual(grid.text(row: 0), " abc      ")
        grid.put("zzz", row: 5, column: 0)
        grid.put("zzz", row: -1, column: 0)
        grid.put("zzz", row: 0, column: 20)
        XCTAssertEqual(grid.text(row: 0), " abc      ")
    }

    func testOverwritingHalfOfAWideCharacterKeepsTheRowWidth() {
        var grid = Grid(width: 6, height: 1)
        grid.put("日本語", row: 0, column: 0)
        grid.put("x", row: 0, column: 0)
        XCTAssertEqual(TextWidth.width(of: grid.text(row: 0)) <= 6, true)
    }

    func testRenderedWithoutColourIsPlainText() {
        var grid = Grid(width: 8, height: 1)
        grid.put("red", row: 0, column: 0, style: Style(tint: .red, bold: true))
        XCTAssertEqual(grid.rendered(row: 0, depth: .none), "red     ")
        XCTAssertFalse(grid.rendered(row: 0, depth: .none).contains("\u{1B}"))
    }

    func testRenderedWithColour() {
        var grid = Grid(width: 5, height: 1)
        grid.put("ab", row: 0, column: 0, style: Style(tint: .red, bold: true))
        XCTAssertEqual(grid.rendered(row: 0, depth: .basic), "\u{1B}[0;1;31mab\u{1B}[0m   ")
        XCTAssertTrue(grid.rendered(row: 0, depth: .palette256).contains("38;5;203"))
        XCTAssertTrue(grid.rendered(row: 0, depth: .trueColor).contains("38;2;240;98;98"))
    }

    func testColorDepthDetection() {
        XCTAssertEqual(ColorDepth.detect(environment: ["TERM": "xterm-256color", "NO_COLOR": "1"]), .none)
        XCTAssertEqual(ColorDepth.detect(environment: ["TERM": "xterm-256color", "NO_COLOR": ""]), .palette256)
        XCTAssertEqual(ColorDepth.detect(environment: ["TERM": "dumb"]), .none)
        XCTAssertEqual(ColorDepth.detect(environment: [:]), .none)
        XCTAssertEqual(ColorDepth.detect(environment: ["TERM": "xterm"]), .basic)
        XCTAssertEqual(ColorDepth.detect(environment: ["TERM": "linux"]), .basic)
        XCTAssertEqual(ColorDepth.detect(environment: ["TERM": "xterm-256color"]), .palette256)
        XCTAssertEqual(ColorDepth.detect(environment: ["TERM": "xterm-256color", "COLORTERM": "truecolor"]), .trueColor)
        XCTAssertEqual(ColorDepth.detect(environment: ["TERM": "xterm", "COLORTERM": "24bit"]), .trueColor)
        // Terminal.app sets TERM_PROGRAM; iTerm2 also sets COLORTERM.
        XCTAssertEqual(ColorDepth.detect(environment: ["TERM": "xterm", "TERM_PROGRAM": "Apple_Terminal"]), .palette256)
        XCTAssertEqual(ColorDepth.detect(environment: ["TERM": "xterm-direct"]), .trueColor)
    }
}

final class LayoutTests: XCTestCase {
    private func content(lines: [Line] = [], users: [User]? = nil, scroll: Int = 0, fromTop: Bool = false,
                         input: String = "") -> ScreenContent {
        var editor = LineEditor()
        editor.setText(input)
        return ScreenContent(title: "The Workshop | #Public Chat | topic", lines: lines, scroll: scroll, fromTop: fromTop,
                             users: users, ownID: 1, statusLeft: "[1:#Public Chat] 2:boards", statusRight: "guest",
                             prompt: "> ", editor: editor)
    }

    func testFrameIsPlainAscii() {
        let users = [User(id: 1, nick: "guest"), User(id: 2, nick: "Ana")]
        let layout = Layout.render(content(lines: [Line(.say, "hello", nick: "Ana")], users: users), width: 80, height: 10)
        let rows = layout.grid.textRows()
        XCTAssertEqual(rows.count, 10)
        for row in rows {
            XCTAssertEqual(row.count, 80)
            XCTAssertTrue(row.unicodeScalars.allSatisfy { $0.isASCII }, row)
        }
        XCTAssertTrue(rows[0].hasPrefix("== The Workshop | #Public Chat | topic ="))
        XCTAssertTrue(rows[8].hasPrefix("-- [1:#Public Chat] 2:boards -"))
        XCTAssertTrue(rows[8].hasSuffix(" guest --"))
        XCTAssertTrue(rows[9].hasPrefix("> "))
    }

    func testConversationFillsFromTheTopThenShowsItsEnd() {
        let few = (1...3).map { Line(.say, "message \($0)", nick: "Ana") }
        let rows = Layout.render(content(lines: few), width: 40, height: 10).grid.textRows()
        // Rows 1...7 are the pane.
        XCTAssertTrue(rows[1].hasPrefix("<Ana> message 1"))
        XCTAssertTrue(rows[3].hasPrefix("<Ana> message 3"))
        XCTAssertEqual(rows[4].trimmingCharacters(in: .whitespaces), "")

        let many = (1...30).map { Line(.say, "message \($0)", nick: "Ana") }
        let full = Layout.render(content(lines: many), width: 40, height: 10).grid.textRows()
        XCTAssertTrue(full[1].hasPrefix("<Ana> message 24"))
        XCTAssertTrue(full[7].hasPrefix("<Ana> message 30"))
    }

    func testPageIsAnchoredAtTheTop() {
        let lines = (1...3).map { Line(.text, "entry \($0)") }
        let rows = Layout.render(content(lines: lines, fromTop: true), width: 40, height: 10).grid.textRows()
        XCTAssertTrue(rows[1].hasPrefix("entry 1"))
        XCTAssertTrue(rows[3].hasPrefix("entry 3"))
    }

    func testUserListIsShownWhenWideEnough() {
        let users = [User(id: 1, nick: "guest"), User(id: 2, nick: "Ana")]
        let wide = Layout.render(content(users: users), width: 80, height: 10).grid.textRows()
        XCTAssertTrue(wide[1].contains("| guest"))
        XCTAssertTrue(wide[2].contains("| Ana"))
        XCTAssertTrue(wide[7].contains("|"))
        let narrow = Layout.render(content(users: users), width: 59, height: 10).grid.textRows()
        XCTAssertFalse(narrow[1].contains("|"))
        XCTAssertFalse(narrow[1].contains("guest"))
    }

    func testViewWithoutUsersHasNoColumn() {
        let rows = Layout.render(content(users: nil), width: 80, height: 10).grid.textRows()
        XCTAssertFalse(rows[1].contains("|"))
    }

    func testMoreUsersThanRows() {
        let users = (1...20).map { User(id: UInt32($0), nick: "user\($0)") }
        let rows = Layout.render(content(users: users), width: 80, height: 8).grid.textRows()
        // Five rows of pane: four users, then how many are left.
        XCTAssertTrue(rows[4].contains("| user4"))
        XCTAssertTrue(rows[5].contains("| +16 more"))
    }

    func testLongMessageIsFoldedUnderItsText() {
        let line = Line(.say, "one two three four five six seven eight nine ten", nick: "Ana")
        let rows = Layout.render(content(lines: [line]), width: 30, height: 10).grid.textRows()
        let pane = rows[1...7].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        XCTAssertEqual(pane.count, 2)
        XCTAssertTrue(pane[0].hasPrefix("<Ana> one two three four five"))
        XCTAssertTrue(pane[1].hasPrefix("      six seven eight nine ten"))
    }

    func testHangingIndentOfFoldedPageText() {
        let line = Line(.text, "  /win <name>   Show another view of the client", hang: 16)
        let rows = Layout.render(content(lines: [line], fromTop: true), width: 34, height: 10).grid.textRows()
        XCTAssertTrue(rows[1].hasPrefix("  /win <name>   Show another view"))
        XCTAssertTrue(rows[2].hasPrefix("                of the client"))
    }

    func testWideTextKeepsRowsAligned() {
        let line = Line(.say, String(repeating: "日本語 ", count: 20), nick: "鈴木")
        let users = [User(id: 2, nick: "鈴木さんの長い名前です本当に")]
        let layout = Layout.render(content(lines: [line], users: users), width: 70, height: 12)
        for row in layout.grid.textRows() {
            XCTAssertEqual(TextWidth.width(of: row), 70, row)
        }
    }

    func testScrollBackShowsOlderLinesAndSaysSo() {
        let lines = (1...30).map { Line(.say, "message \($0)", nick: "Ana") }
        let bottom = Layout.render(content(lines: lines), width: 40, height: 10)
        XCTAssertTrue(bottom.grid.text(row: 7).hasPrefix("<Ana> message 30"))
        XCTAssertEqual(bottom.pageRows, 6)

        let back = Layout.render(content(lines: lines, scroll: 6), width: 40, height: 10)
        XCTAssertTrue(back.grid.text(row: 7).hasPrefix("<Ana> message 24"))
        XCTAssertTrue(back.grid.text(row: 8).contains("scrolled back 6"))

        // Scrolling past the first line stops there.
        let far = Layout.render(content(lines: lines, scroll: 1000), width: 40, height: 10)
        XCTAssertEqual(far.scroll, 23)
        XCTAssertTrue(far.grid.text(row: 1).hasPrefix("<Ana> message 1 "))
    }

    func testPageScrollIsClamped() {
        let lines = (1...30).map { Line(.text, "entry \($0)") }
        let layout = Layout.render(content(lines: lines, scroll: 1000, fromTop: true), width: 40, height: 10)
        XCTAssertEqual(layout.scroll, 23)
        XCTAssertTrue(layout.grid.text(row: 7).hasPrefix("entry 30"))
        XCTAssertTrue(layout.grid.text(row: 8).contains("(100%)"))
    }

    func testCursorFollowsTheInput() {
        let layout = Layout.render(content(input: "hello"), width: 40, height: 10)
        XCTAssertEqual(layout.cursorRow, 9)
        XCTAssertEqual(layout.cursorColumn, 7)
        XCTAssertTrue(layout.grid.text(row: 9).hasPrefix("> hello"))
    }

    func testLongInputKeepsTheCursorOnScreen() {
        let layout = Layout.render(content(input: String(repeating: "word ", count: 40)), width: 30, height: 10)
        XCTAssertLessThan(layout.cursorColumn, 30)
        XCTAssertTrue(layout.grid.text(row: 9).hasPrefix("> <"))
    }

    func testTinyTerminalsDoNotCrash() {
        let lines = (1...5).map { Line(.say, "message \($0)", nick: "Ana") }
        let users = [User(id: 2, nick: "Ana")]
        for width in 0...12 {
            for height in 0...6 {
                let layout = Layout.render(content(lines: lines, users: users, input: "some text"), width: width, height: height)
                XCTAssertEqual(layout.grid.textRows().count, height)
                if width > 0, height > 0 {
                    XCTAssertLessThan(layout.cursorColumn, width)
                    XCTAssertLessThan(layout.cursorRow, height)
                }
            }
        }
    }

    func testShortTerminalKeepsTheInputLine() {
        let two = Layout.render(content(lines: [Line(.say, "hi", nick: "Ana")], input: "abc"), width: 40, height: 2)
        XCTAssertTrue(two.grid.text(row: 0).hasPrefix("<Ana> hi"))
        XCTAssertTrue(two.grid.text(row: 1).hasPrefix("> abc"))
        let three = Layout.render(content(input: "abc"), width: 40, height: 3)
        XCTAssertTrue(three.grid.text(row: 1).hasPrefix("-- "))
    }

    func testLineKindsHaveDistinctPrefixes() {
        let lines = [Line(.say, "said", nick: "Ana"), Line(.action, "waves", nick: "Ana"), Line(.info, "note"),
                     Line(.error, "bad"), Line(.heading, "Title"), Line(.text, "body")]
        let rows = Layout.render(content(lines: lines), width: 40, height: 10).grid.textRows()
        XCTAssertTrue(rows[1].hasPrefix("<Ana> said"))
        XCTAssertTrue(rows[2].hasPrefix("* Ana waves"))
        XCTAssertTrue(rows[3].hasPrefix("-- note"))
        XCTAssertTrue(rows[4].hasPrefix("!! bad"))
        XCTAssertTrue(rows[5].hasPrefix("== Title"))
        XCTAssertTrue(rows[6].hasPrefix("body"))
        XCTAssertEqual(lines.map { $0.plain }, ["<Ana> said", "* Ana waves", "-- note", "!! bad", "== Title", "body"])
    }

    func testTimeIsShownBeforeConversationLines() {
        var content = content(lines: [Line(.say, "hi", nick: "Ana"), Line(.text, "page")])
        content.timeText = { _ in "12:34" }
        let rows = Layout.render(content, width: 40, height: 10).grid.textRows()
        XCTAssertTrue(rows[1].hasPrefix("12:34 <Ana> hi"))
        XCTAssertTrue(rows[2].hasPrefix("page"))
    }
}

final class WindowsScreenTests: XCTestCase {
    func testColoursOfTheConsole() {
        XCTAssertEqual(ColorDepth.detectOnWindows(environment: [:]), .trueColor)
        XCTAssertEqual(ColorDepth.detectOnWindows(environment: ["TERM": "xterm"]), .trueColor)
        XCTAssertEqual(ColorDepth.detectOnWindows(environment: ["TERM": "dumb"]), .none)
        XCTAssertEqual(ColorDepth.detectOnWindows(environment: ["NO_COLOR": "1"]), .none)
        XCTAssertEqual(ColorDepth.detectOnWindows(environment: ["NO_COLOR": ""]), .trueColor)
    }

    func testTheColumnIsGivenAgainAfterDisputedCharacters() {
        var grid = Grid(width: 8, height: 1)
        grid.put("é🙂a日", row: 0, column: 0)
        // Elsewhere the row is written as it is.
        XCTAssertEqual(grid.rendered(row: 0, depth: .none), "é🙂a日  ")
        XCTAssertEqual(grid.rendered(row: 0, depth: .none, placing: true), "é🙂\u{1B}[4Ga日\u{1B}[7G  ")

        // An accent written apart is joined to its letter: the console would give it a column.
        var apart = Grid(width: 3, height: 1)
        apart.put("e\u{301}x", row: 0, column: 0)
        XCTAssertEqual(Array(apart.rendered(row: 0, depth: .none, placing: true).unicodeScalars), Array("\u{E9}x ".unicodeScalars))
        XCTAssertEqual(apart.rendered(row: 0, depth: .none).unicodeScalars.count, 4)

        // Nothing to place after the last column.
        var full = Grid(width: 2, height: 1)
        full.put("日", row: 0, column: 0)
        XCTAssertEqual(full.rendered(row: 0, depth: .none, placing: true), "日")
    }
}
