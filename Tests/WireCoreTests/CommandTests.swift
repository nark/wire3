import XCTest
@testable import WireCore

final class CommandParserTests: XCTestCase {
    func testPlainTextAndEmptyLines() {
        XCTAssertEqual(CommandParser.parse("hello there"), .text("hello there"))
        XCTAssertEqual(CommandParser.parse(""), .empty)
        XCTAssertEqual(CommandParser.parse("   "), .empty)
    }

    func testDoubleSlashSaysASlash() {
        XCTAssertEqual(CommandParser.parse("//etc/hosts is a file"), .text("/etc/hosts is a file"))
    }

    func testSimpleCommandsAndAliases() {
        XCTAssertEqual(CommandParser.parse("/quit"), .command(.quit))
        XCTAssertEqual(CommandParser.parse("/q"), .command(.quit))
        XCTAssertEqual(CommandParser.parse("/QUIT"), .command(.quit))
        XCTAssertEqual(CommandParser.parse("/help"), .command(.help(nil)))
        XCTAssertEqual(CommandParser.parse("/help join"), .command(.help("join")))
        XCTAssertEqual(CommandParser.parse("/who"), .command(.who))
        XCTAssertEqual(CommandParser.parse("/boards"), .command(.boards))
        XCTAssertEqual(CommandParser.parse("/ls"), .command(.files(nil)))
        XCTAssertEqual(CommandParser.parse("/files /Docs"), .command(.files("/Docs")))
        XCTAssertEqual(CommandParser.parse("/next"), .command(.nextWindow))
    }

    func testJoinAndLeave() {
        XCTAssertEqual(CommandParser.parse("/join"), .command(.join(nil)))
        XCTAssertEqual(CommandParser.parse("/join Back Room"), .command(.join("Back Room")))
        XCTAssertEqual(CommandParser.parse("/leave"), .command(.leave(nil)))
        XCTAssertEqual(CommandParser.parse("/part 2"), .command(.leave("2")))
    }

    func testMessage() {
        XCTAssertEqual(CommandParser.parse("/msg Ana hello you"), .command(.message(nick: "Ana", text: "hello you")))
        XCTAssertEqual(CommandParser.parse("/msg \"Jean Luc\" hello"), .command(.message(nick: "Jean Luc", text: "hello")))
        XCTAssertEqual(CommandParser.parse("/msg \"a \\\"b\\\"\" hi"), .command(.message(nick: "a \"b\"", text: "hi")))
        XCTAssertEqual(CommandParser.parse("/msg Ana"), .invalid("Usage: /msg <nick> <text>"))
        XCTAssertEqual(CommandParser.parse("/msg"), .invalid("Usage: /msg <nick> <text>"))
    }

    func testTextIsKeptAsTyped() {
        XCTAssertEqual(CommandParser.parse("/me  waves | twice"), .command(.action("waves | twice")))
        XCTAssertEqual(CommandParser.parse("/topic"), .command(.topic(nil)))
        XCTAssertEqual(CommandParser.parse("/topic New topic"), .command(.topic("New topic")))
        XCTAssertEqual(CommandParser.parse("/status"), .command(.status("")))
        XCTAssertEqual(CommandParser.parse("/status away for lunch"), .command(.status("away for lunch")))
    }

    func testPost() {
        XCTAssertEqual(CommandParser.parse("/post General | Hello | First line | with a bar"),
                       .command(.post(board: "General", subject: "Hello", text: "First line | with a bar")))
        XCTAssertEqual(CommandParser.parse("/postfile General | Hello | ~/a file.md"),
                       .command(.postFile(board: "General", subject: "Hello", path: "~/a file.md")))
        XCTAssertEqual(CommandParser.parse("/post General | Hello"), .invalid("Usage: /post <board or number> | <subject> | <text>"))
        XCTAssertEqual(CommandParser.parse("/post General |  | text"), .invalid("Usage: /post <board or number> | <subject> | <text>"))
    }

    func testInfoIsServerOrFile() {
        XCTAssertEqual(CommandParser.parse("/info"), .command(.serverInfo))
        XCTAssertEqual(CommandParser.parse("/info 3"), .command(.fileInfo("3")))
        XCTAssertEqual(CommandParser.parse("/info \"My File.txt\""), .command(.fileInfo("My File.txt")))
    }

    func testTransfers() {
        XCTAssertEqual(CommandParser.parse("/get 3"), .command(.get(remote: "3", local: nil)))
        XCTAssertEqual(CommandParser.parse("/get /Docs/a.txt ~/a.txt"), .command(.get(remote: "/Docs/a.txt", local: "~/a.txt")))
        XCTAssertEqual(CommandParser.parse("/get \"/My Docs/a b.txt\" \"/tmp/a b.txt\""),
                       .command(.get(remote: "/My Docs/a b.txt", local: "/tmp/a b.txt")))
        XCTAssertEqual(CommandParser.parse("/put notes.txt"), .command(.put(local: "notes.txt", remote: nil)))
        XCTAssertEqual(CommandParser.parse("/put notes.txt /Uploads"), .command(.put(local: "notes.txt", remote: "/Uploads")))
        XCTAssertEqual(CommandParser.parse("/get"), .invalid("Usage: /get <path or number> [local path]"))
    }

    func testBatchCommands() {
        XCTAssertEqual(CommandParser.parse("/sleep 1.5"), .command(.sleep(1.5)))
        XCTAssertEqual(CommandParser.parse("/sleep soon"), .invalid("Usage: /sleep <seconds>"))
        XCTAssertEqual(CommandParser.parse("/sleep -1"), .invalid("Usage: /sleep <seconds>"))
        XCTAssertEqual(CommandParser.parse("/wait"), .command(.wait))
    }

    func testUnknownCommand() {
        XCTAssertEqual(CommandParser.parse("/frobnicate now"), .invalid("Unknown command /frobnicate. Type /help for the list."))
    }

    func testEveryDocumentedCommandParses() {
        for entry in CommandParser.help {
            for name in [entry.name] + entry.aliases {
                switch CommandParser.parse("/\(name) a | b | c") {
                case .command, .invalid:
                    break
                default:
                    XCTFail("/\(name) is documented but not parsed as a command")
                }
                if case .invalid(let message) = CommandParser.parse("/\(name) a | b | c") {
                    XCTAssertTrue(message.hasPrefix("Usage:"), "/\(name): \(message)")
                }
            }
        }
    }

    func testHelpNamesAreUnique() {
        var seen = Set<String>()
        for entry in CommandParser.help {
            for name in [entry.name] + entry.aliases {
                XCTAssertTrue(seen.insert(name).inserted, "\(name) is declared twice")
            }
        }
    }
}

final class TargetTests: XCTestCase {
    func testHostOnly() throws {
        XCTAssertEqual(try Target.parse("example.org"), Target(host: "example.org", port: 4871))
    }

    func testFullAddress() throws {
        XCTAssertEqual(try Target.parse("wired://ana:secret@example.org:4000"),
                       Target(host: "example.org", port: 4000, login: "ana", password: "secret"))
    }

    func testLoginWithoutPassword() throws {
        let target = try Target.parse("ana@example.org")
        XCTAssertEqual(target.login, "ana")
        XCTAssertNil(target.password)
    }

    func testEmptyPasswordIsNotAMissingOne() throws {
        XCTAssertEqual(try Target.parse("guest:@example.org").password, "")
    }

    func testPasswordWithSpecialCharacters() throws {
        XCTAssertEqual(try Target.parse("ana:p@ss:w/rd@example.org").password, "p@ss:w/rd")
        XCTAssertEqual(try Target.parse("ana:p%40ss%3Aw%2Frd@example.org").password, "p@ss:w/rd")
        XCTAssertEqual(try Target.parse("wired://l%C3%A9a:x@h").login, "léa")
    }

    func testIPv6() throws {
        XCTAssertEqual(try Target.parse("[::1]:4000"), Target(host: "::1", port: 4000))
        XCTAssertEqual(try Target.parse("ana@[fe80::1]"), Target(host: "fe80::1", port: 4871, login: "ana"))
        XCTAssertEqual(try Target.parse("::1").host, "::1")
    }

    func testPathIsIgnored() throws {
        XCTAssertEqual(try Target.parse("wired://example.org:4000/Files/x"), Target(host: "example.org", port: 4000))
    }

    func testErrors() {
        XCTAssertThrowsError(try Target.parse("")) { XCTAssertEqual($0 as? Target.ParseError, .empty) }
        XCTAssertThrowsError(try Target.parse("ana@")) { XCTAssertEqual($0 as? Target.ParseError, .noHost) }
        XCTAssertThrowsError(try Target.parse("host:abc")) { XCTAssertEqual($0 as? Target.ParseError, .badPort("abc")) }
        XCTAssertThrowsError(try Target.parse("host:70000")) { XCTAssertEqual($0 as? Target.ParseError, .badPort("70000")) }
        XCTAssertThrowsError(try Target.parse("http://host")) { XCTAssertEqual($0 as? Target.ParseError, .badScheme("http")) }
    }

    func testDisplayNeverShowsThePassword() throws {
        XCTAssertEqual(try Target.parse("ana:secret@example.org:4000").display, "ana@example.org:4000")
        XCTAssertEqual(try Target.parse("example.org").display, "example.org")
        XCTAssertEqual(try Target.parse("[::1]:4000").display, "[::1]:4000")
    }

    func testEncodeRoundTrip() throws {
        let password = "p@ss:w/rd é%#?"
        let parsed = try Target.parse("ana:\(Target.encode(password))@host")
        XCTAssertEqual(parsed.password, password)
    }
}

final class OptionsTests: XCTestCase {
    func testDefaults() throws {
        let options = try Options.parse([])
        XCTAssertNil(options.target)
        XCTAssertFalse(options.batch)
        XCTAssertEqual(options.linger, 1)
    }

    func testEverything() throws {
        let options = try Options.parse(["--nick", "Ana", "--status=at work", "--icon", "me.png", "--batch", "--downloads", "/tmp/dl",
                                         "--linger", "2.5", "--no-color", "--debug", "ana@host"])
        XCTAssertEqual(options.nick, "Ana")
        XCTAssertEqual(options.status, "at work")
        XCTAssertEqual(options.icon, "me.png")
        XCTAssertTrue(options.batch)
        XCTAssertEqual(options.downloads, "/tmp/dl")
        XCTAssertEqual(options.linger, 2.5)
        XCTAssertTrue(options.noColor)
        XCTAssertFalse(options.bell, "silent unless asked")
        XCTAssertTrue(try Options.parse(["--bell", "host"]).bell)
        XCTAssertTrue(options.debug)
        XCTAssertEqual(options.target, "ana@host")
    }

    func testHelpAndVersion() throws {
        XCTAssertTrue(try Options.parse(["--help"]).help)
        XCTAssertTrue(try Options.parse(["-h"]).help)
        XCTAssertTrue(try Options.parse(["--version"]).version)
        XCTAssertTrue(try Options.parse(["-V"]).version)
    }

    func testErrors() {
        XCTAssertThrowsError(try Options.parse(["--nick"]))
        XCTAssertThrowsError(try Options.parse(["--frob"]))
        XCTAssertThrowsError(try Options.parse(["a", "b"]))
        XCTAssertThrowsError(try Options.parse(["--linger", "soon"]))
    }

    func testDoubleDashEndsOptions() throws {
        XCTAssertEqual(try Options.parse(["--", "--odd-host"]).target, "--odd-host")
    }

    func testUsageMentionsEveryOption() {
        for option in ["--nick", "--status", "--icon", "--downloads", "--batch", "--linger", "--spec", "--no-color", "--debug", "--help", "--version"] {
            XCTAssertTrue(Options.usage.contains(option), option)
        }
    }
}
