import XCTest
@testable import WireCore

final class TextWidthTests: XCTestCase {
    func testAsciiIsOneColumnPerCharacter() {
        XCTAssertEqual(TextWidth.width(of: "hello"), 5)
        XCTAssertEqual(TextWidth.width(of: ""), 0)
    }

    func testAccentedLettersAreOneColumn() {
        XCTAssertEqual(TextWidth.width(of: "été"), 3)
        // The same word with combining accents: the marks take no column.
        XCTAssertEqual(TextWidth.width(of: "e\u{301}te\u{301}"), 3)
    }

    func testEastAsianWideCharactersAreTwoColumns() {
        XCTAssertEqual(TextWidth.width(of: "日本語"), 6)
        XCTAssertEqual(TextWidth.width(of: "한글"), 4)
        XCTAssertEqual(TextWidth.width(of: "ａ"), 2)
    }

    func testEmojiAreTwoColumns() {
        XCTAssertEqual(TextWidth.width(of: "🎉"), 2)
        // A family joined by zero-width joiners is one character, two columns.
        XCTAssertEqual(TextWidth.width(of: "👨‍👩‍👧"), 2)
        // A flag is two regional indicators, shown as one sign.
        XCTAssertEqual(TextWidth.width(of: "🇫🇷"), 2)
        // A sign made an emoji by the variation selector.
        XCTAssertEqual(TextWidth.width(of: "❤️"), 2)
    }

    func testControlCharactersTakeNoColumn() {
        XCTAssertEqual(TextWidth.width(of: "a\u{1B}b"), 2)
        XCTAssertEqual(TextWidth.width(of: "\u{200B}"), 0)
    }

    func testTruncateNeverCutsAWideCharacter() {
        XCTAssertEqual(TextWidth.truncate("日本語", to: 5), "日本>")
        XCTAssertEqual(TextWidth.truncate("日本語", to: 4), "日>")
        XCTAssertEqual(TextWidth.truncate("日本語", to: 6), "日本語")
        XCTAssertEqual(TextWidth.truncate("abcdef", to: 4), "abc>")
        XCTAssertEqual(TextWidth.truncate("abcdef", to: 4, marker: false), "abcd")
        XCTAssertEqual(TextWidth.truncate("abc", to: 0), "")
    }

    func testPadGivesExactWidth() {
        XCTAssertEqual(TextWidth.pad("ab", to: 5), "ab   ")
        XCTAssertEqual(TextWidth.width(of: TextWidth.pad("日本語", to: 5)), 5)
        XCTAssertEqual(TextWidth.padLeft("7", to: 3), "  7")
        XCTAssertEqual(TextWidth.padLeft("1234", to: 3), "1234")
    }

    func testSanitizeRemovesWhatCouldDriveTheTerminal() {
        XCTAssertEqual(TextWidth.sanitize("a\u{1B}[2Jb"), "a[2Jb")
        XCTAssertEqual(TextWidth.sanitize("bell\u{07} del\u{7F} c1\u{9B}"), "bell del c1")
        XCTAssertEqual(TextWidth.sanitize("tab\there"), "tab here")
        XCTAssertEqual(TextWidth.sanitize("one\r\ntwo"), "one two")
        XCTAssertEqual(TextWidth.sanitize("one\r\ntwo", keepNewlines: true), "one\ntwo")
        // A right-to-left override could show another text than the one sent.
        XCTAssertEqual(TextWidth.sanitize("abc\u{202E}def"), "abcdef")
        XCTAssertEqual(TextWidth.sanitize("été 日本 🎉"), "été 日本 🎉")
    }
}

final class TextWrapTests: XCTestCase {
    func testShortTextIsOneLine() {
        XCTAssertEqual(TextWrap.wrap("hello world", width: 20), ["hello world"])
        XCTAssertEqual(TextWrap.wrap("", width: 20), [""])
    }

    func testFoldsBetweenWords() {
        XCTAssertEqual(TextWrap.wrap("the quick brown fox jumps", width: 10), ["the quick", "brown fox", "jumps"])
    }

    func testEveryLineFitsTheWidth() {
        let text = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod 日本語のテキスト tempor 🎉🎉🎉 incididunt"
        for width in 1...40 {
            for line in TextWrap.wrap(text, width: width) {
                // A character wider than the line cannot be made to fit.
                XCTAssertLessThanOrEqual(TextWidth.width(of: line), max(width, 2), "width \(width): \(line)")
            }
        }
    }

    func testNothingIsLostButSpaces() {
        let text = "alpha beta   gamma delta-epsilon-zeta-eta-theta iota"
        let folded = TextWrap.wrap(text, width: 7).joined()
        XCTAssertEqual(folded.filter { $0 != " " }, text.filter { $0 != " " })
    }

    func testLongWordIsCut() {
        XCTAssertEqual(TextWrap.wrap("abcdefghij", width: 4), ["abcd", "efgh", "ij"])
        XCTAssertEqual(TextWrap.wrap("ab cdefghij", width: 4), ["ab", "cdef", "ghij"])
    }

    func testWideCharactersCountDouble() {
        XCTAssertEqual(TextWrap.wrap("日本語日本語", width: 6), ["日本語", "日本語"])
        XCTAssertEqual(TextWrap.wrap("日本語日本語", width: 5), ["日本", "語日", "本語"])
    }

    func testIndentAppliesToFollowingLines() {
        XCTAssertEqual(TextWrap.wrap("one two three four", width: 12, indent: 4), ["one two", "    three", "    four"])
    }

    func testLeadingSpacesAreKept() {
        XCTAssertEqual(TextWrap.wrap("  indented code", width: 40), ["  indented code"])
    }

    func testParagraphs() {
        XCTAssertEqual(TextWrap.wrapParagraphs("one\n\ntwo three", width: 5), ["one", "", "two", "three"])
    }
}

final class FormatTests: XCTestCase {
    func testBytes() {
        XCTAssertEqual(Format.bytes(0), "0 B")
        XCTAssertEqual(Format.bytes(1023), "1023 B")
        XCTAssertEqual(Format.bytes(1024), "1 KB")
        XCTAssertEqual(Format.bytes(1536), "1.5 KB")
        XCTAssertEqual(Format.bytes(31_457_280), "30 MB")
        XCTAssertEqual(Format.bytes(10_000_000), "9.5 MB")
        XCTAssertEqual(Format.bytes(5 * 1024 * 1024 * 1024), "5 GB")
    }

    func testProgressBar() {
        XCTAssertEqual(Format.progressBar(done: 0, total: 100, width: 10), "[..........]   0%")
        XCTAssertEqual(Format.progressBar(done: 50, total: 100, width: 10), "[#####.....]  50%")
        XCTAssertEqual(Format.progressBar(done: 100, total: 100, width: 10), "[##########] 100%")
        XCTAssertEqual(Format.progressBar(done: 150, total: 100, width: 10), "[##########] 100%")
        // An empty file is complete.
        XCTAssertEqual(Format.progressBar(done: 0, total: 0, width: 10), "[##########] 100%")
    }

    func testDuration() {
        XCTAssertEqual(Format.duration(7), "7s")
        XCTAssertEqual(Format.duration(126), "2m 6s")
        XCTAssertEqual(Format.duration(3 * 3600 + 240), "3h 4m")
        XCTAssertEqual(Format.duration(86400 + 7200), "1d 2h")
    }

    func testRemotePath() {
        XCTAssertEqual(Format.remotePath("Docs", relativeTo: "/"), "/Docs")
        XCTAssertEqual(Format.remotePath("a.txt", relativeTo: "/Docs"), "/Docs/a.txt")
        XCTAssertEqual(Format.remotePath("..", relativeTo: "/Docs/Old"), "/Docs")
        XCTAssertEqual(Format.remotePath("../..", relativeTo: "/Docs"), "/")
        XCTAssertEqual(Format.remotePath("/Other/x", relativeTo: "/Docs"), "/Other/x")
        XCTAssertEqual(Format.remotePath("./a/../b/", relativeTo: "/Docs"), "/Docs/b")
        XCTAssertEqual(Format.lastComponent("/Docs/a.txt"), "a.txt")
        XCTAssertEqual(Format.lastComponent("/"), "/")
    }

    func testBackoffDoublesUpToTheCeiling() {
        var backoff = Backoff(first: 2, ceiling: 60)
        XCTAssertEqual((0..<7).map { _ in backoff.next() }, [2, 4, 8, 16, 32, 60, 60])
        XCTAssertEqual(backoff.attempt, 7)
        backoff.reset()
        XCTAssertEqual(backoff.next(), 2)
    }

    func testBackoffNeverOverflows() {
        var backoff = Backoff()
        for _ in 0..<200 { XCTAssertLessThanOrEqual(backoff.next(), 60) }
    }
}
