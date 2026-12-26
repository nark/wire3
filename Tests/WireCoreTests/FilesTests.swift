import XCTest
@testable import WireCore
#if os(Windows)
import WiredSwift
#endif

final class ConfigTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("wire-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    #if os(Windows)
    func testPathsFollowXDG() {
        for xdg in ["C:\\custom\\config", "C:/custom/config"] {
            let withXDG = ConfigPaths(environment: ["XDG_CONFIG_HOME": xdg], home: "D:\\Users\\ana")
            XCTAssertEqual(withXDG.configFile, URL(fileURLWithPath: "C:/custom/config/wire/config.json"))
            XCTAssertEqual(withXDG.knownServersFile, URL(fileURLWithPath: "C:/custom/config/wire/known_servers.json"))
        }
        // The last three depend on the current drive or on its current folder.
        for xdg in [nil, "", "relative\\dir", "\\config", "/config", "C:config"] {
            let without = ConfigPaths(environment: ["XDG_CONFIG_HOME": xdg].compactMapValues { $0 }, home: "D:\\Users\\ana")
            XCTAssertEqual(without.configFile, URL(fileURLWithPath: "D:/Users/ana/.config/wire/config.json"), xdg ?? "none")
        }
    }
    #else
    func testPathsFollowXDG() {
        let withXDG = ConfigPaths(environment: ["XDG_CONFIG_HOME": "/custom/config"], home: "/home/ana")
        XCTAssertEqual(withXDG.configFile.path, "/custom/config/wire/config.json")
        XCTAssertEqual(withXDG.knownServersFile.path, "/custom/config/wire/known_servers.json")

        let without = ConfigPaths(environment: [:], home: "/home/ana")
        XCTAssertEqual(without.configFile.path, "/home/ana/.config/wire/config.json")

        // The specification wants an absolute path: anything else is ignored.
        let relative = ConfigPaths(environment: ["XDG_CONFIG_HOME": "relative/dir"], home: "/home/ana")
        XCTAssertEqual(relative.directory.path, "/home/ana/.config/wire")
        let empty = ConfigPaths(environment: ["XDG_CONFIG_HOME": ""], home: "/Users/ana")
        XCTAssertEqual(empty.directory.path, "/Users/ana/.config/wire")
    }
    #endif

    func testMissingFileIsAnEmptyConfiguration() throws {
        let config = try ConfigStore.load(from: directory.appendingPathComponent("none.json"))
        XCTAssertEqual(config, WireConfig())
    }

    func testSaveAndLoad() throws {
        let file = directory.appendingPathComponent("sub/config.json")
        var config = WireConfig(nick: "Ana", status: "here", downloads: "/tmp/dl", bell: true)
        config.setBookmark(Bookmark(name: "workshop", host: "example.org", port: 4000, login: "ana", nick: "Ana"))
        try ConfigStore.save(config, to: file)
        XCTAssertEqual(try ConfigStore.load(from: file), config)
    }

    func testFilesArePrivate() throws {
        let file = directory.appendingPathComponent("private/config.json")
        try ConfigStore.save(WireConfig(), to: file)
        #if os(Windows)
        XCTAssertTrue(try WiredSwift.PrivateFile.isPrivate(atPath: file.path))
        XCTAssertTrue(try WiredSwift.PrivateFile.isPrivate(atPath: file.deletingLastPathComponent().path))
        #else
        let fileMode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(fileMode?.intValue, 0o600)
        let directoryMode = try FileManager.default.attributesOfItem(atPath: file.deletingLastPathComponent().path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(directoryMode?.intValue, 0o700)
        #endif
    }

    func testSavedBookmarkHasNoPassword() throws {
        var config = WireConfig()
        config.setBookmark(Bookmark(name: "workshop", host: "example.org"))
        let text = String(decoding: try ConfigStore.encode(config), as: UTF8.self)
        XCTAssertFalse(text.contains("password"))
    }

    func testHandWrittenFileWithDefaults() throws {
        let file = directory.appendingPathComponent("config.json")
        try Data(#"{"bookmarks":[{"name":"home","host":"10.0.0.2","password":"by hand"}]}"#.utf8).write(to: file)
        let config = try ConfigStore.load(from: file)
        XCTAssertEqual(config.bookmarks, [Bookmark(name: "home", host: "10.0.0.2", port: 4871, login: "guest", password: "by hand")])
        XCTAssertEqual(config.bookmark(named: "HOME")?.host, "10.0.0.2")
        XCTAssertNil(config.bookmark(named: "work"))
    }

    func testReplacingABookmarkKeepsAPasswordWrittenByHand() {
        var config = WireConfig(bookmarks: [Bookmark(name: "home", host: "h", login: "ana", password: "by hand")])
        config.setBookmark(Bookmark(name: "Home", host: "h", login: "ana", nick: "Ana"))
        XCTAssertEqual(config.bookmarks.count, 1)
        XCTAssertEqual(config.bookmarks[0].password, "by hand")
        XCTAssertEqual(config.bookmarks[0].nick, "Ana")
        // Another login: the old password is not the new account's.
        config.setBookmark(Bookmark(name: "home", host: "h", login: "bob"))
        XCTAssertNil(config.bookmarks[0].password)
    }

    func testBrokenFileIsAnErrorAndIsNotOverwritten() throws {
        let file = directory.appendingPathComponent("config.json")
        try Data("{ not json".utf8).write(to: file)
        XCTAssertThrowsError(try ConfigStore.load(from: file)) { error in
            XCTAssertTrue("\(error)".contains(file.path))
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{ not json")
    }
}

final class ServerRefusalTests: XCTestCase {
    func testRefusalExplanationSaysWhatToDo() {
        let lines = ServerRefusal.explanation(host: "example.org", port: 4871, shown: "bb", recorded: "aa",
                                              postQuantum: false, file: "/home/ana/.config/wire/known_servers.json")
        let text = lines.joined(separator: "\n")
        XCTAssertTrue(text.contains("recorded: aa"))
        XCTAssertTrue(text.contains("shown:    bb"))
        XCTAssertTrue(text.contains("\"example.org:4871\""))
        XCTAssertTrue(text.contains("/home/ana/.config/wire/known_servers.json"))
        let none = ServerRefusal.explanation(host: "h", port: 1, shown: "", recorded: "aa", postQuantum: true, file: "f")
        XCTAssertTrue(none.joined().contains("(none)"))
        XCTAssertTrue(none[0].contains("post-quantum"))
    }
}

final class IconFileTests: XCTestCase {
    func testOnlySmallPicturesAreAccepted() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wire-icon-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
        for picture in [png, Data([0xFF, 0xD8, 0xFF, 0xE0])] {
            try picture.write(to: file)
            XCTAssertEqual(IconFile.read(file.path), .success(picture))
        }
        for other in [Data(), Data("text".utf8), png + Data(count: IconFile.largestSize)] {
            try other.write(to: file)
            if case .success = IconFile.read(file.path) { XCTFail("accepted \(other.count) bytes") }
        }
        if case .success = IconFile.read(file.path + ".none") { XCTFail("a missing file") }
    }
}
