import XCTest
@testable import WireCore

final class ConfigTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("wire-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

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

    func testMissingFileIsAnEmptyConfiguration() throws {
        let config = try ConfigStore.load(from: directory.appendingPathComponent("none.json"))
        XCTAssertEqual(config, WireConfig())
    }

    func testSaveAndLoad() throws {
        let file = directory.appendingPathComponent("sub/config.json")
        var config = WireConfig(nick: "Ana", status: "here", downloads: "/tmp/dl")
        config.setBookmark(Bookmark(name: "workshop", host: "example.org", port: 4000, login: "ana", nick: "Ana"))
        try ConfigStore.save(config, to: file)
        XCTAssertEqual(try ConfigStore.load(from: file), config)
    }

    func testFilesArePrivate() throws {
        let file = directory.appendingPathComponent("private/config.json")
        try ConfigStore.save(WireConfig(), to: file)
        let fileMode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(fileMode?.intValue, 0o600)
        let directoryMode = try FileManager.default.attributesOfItem(atPath: file.deletingLastPathComponent().path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(directoryMode?.intValue, 0o700)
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

final class TrustStoreTests: XCTestCase {
    private var file: URL!

    override func setUpWithError() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("wire-trust-\(UUID().uuidString)")
        file = directory.appendingPathComponent("known_servers.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    func testFirstContactIsRecordedThenKnown() {
        let store = TrustStore(fileURL: file)
        XCTAssertEqual(store.decide(fingerprint: "aa", host: "example.org", port: 4871), .recorded)
        XCTAssertEqual(store.decide(fingerprint: "aa", host: "example.org", port: 4871), .known)
        XCTAssertEqual(store.fingerprint(host: "example.org", port: 4871), "aa")
    }

    func testChangedIdentityIsRefusedAndNotReplaced() {
        let store = TrustStore(fileURL: file)
        _ = store.decide(fingerprint: "aa", host: "example.org", port: 4871)
        XCTAssertEqual(store.decide(fingerprint: "bb", host: "example.org", port: 4871), .refused(recorded: "aa"))
        // The refusal changed nothing: the original is still the one trusted.
        XCTAssertEqual(store.decide(fingerprint: "aa", host: "example.org", port: 4871), .known)
    }

    func testIdentityThatDisappearsIsRefused() {
        let store = TrustStore(fileURL: file)
        _ = store.decide(fingerprint: "aa", host: "example.org", port: 4871)
        XCTAssertEqual(store.decide(fingerprint: "", host: "example.org", port: 4871), .refused(recorded: "aa"))
    }

    func testServerWithoutIdentityIsNotRecorded() {
        let store = TrustStore(fileURL: file)
        XCTAssertEqual(store.decide(fingerprint: "", host: "old.example.org", port: 4871), .withoutIdentity)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        // It may show one later.
        XCTAssertEqual(store.decide(fingerprint: "aa", host: "old.example.org", port: 4871), .recorded)
    }

    func testServersAreTellApartByHostAndPort() {
        let store = TrustStore(fileURL: file)
        XCTAssertEqual(store.decide(fingerprint: "aa", host: "example.org", port: 4871), .recorded)
        XCTAssertEqual(store.decide(fingerprint: "bb", host: "example.org", port: 4872), .recorded)
        XCTAssertEqual(store.decide(fingerprint: "cc", host: "other.org", port: 4871), .recorded)
        XCTAssertEqual(store.decide(fingerprint: "aa", host: "EXAMPLE.org", port: 4871), .known)
    }

    func testPostQuantumIdentityIsKeptBesideTheOther() {
        let store = TrustStore(fileURL: file)
        XCTAssertEqual(store.decide(fingerprint: "aa", host: "h", port: 1), .recorded)
        XCTAssertEqual(store.decidePostQuantum(fingerprint: nil, host: "h", port: 1), .withoutIdentity)
        XCTAssertEqual(store.decidePostQuantum(fingerprint: "pq", host: "h", port: 1), .recorded)
        XCTAssertEqual(store.decidePostQuantum(fingerprint: "pq", host: "h", port: 1), .known)
        // Once seen it is expected: leaving it out is refused like a change.
        XCTAssertEqual(store.decidePostQuantum(fingerprint: nil, host: "h", port: 1), .refused(recorded: "pq"))
        XCTAssertEqual(store.decidePostQuantum(fingerprint: "other", host: "h", port: 1), .refused(recorded: "pq"))
        XCTAssertEqual(store.decide(fingerprint: "aa", host: "h", port: 1), .known)
    }

    func testPersistsAcrossInstancesInAPrivateFile() throws {
        _ = TrustStore(fileURL: file).decide(fingerprint: "aa", host: "example.org", port: 4871)
        let again = TrustStore(fileURL: file)
        XCTAssertNil(again.loadError)
        XCTAssertEqual(again.decide(fingerprint: "aa", host: "example.org", port: 4871), .known)
        XCTAssertEqual(again.decide(fingerprint: "zz", host: "example.org", port: 4871), .refused(recorded: "aa"))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        let decoded = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
        XCTAssertEqual(decoded, ["example.org:4871": "aa"])
    }

    func testUnreadableFileIsReportedAndLeftAlone() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: file)
        let store = TrustStore(fileURL: file)
        XCTAssertNotNil(store.loadError)
        _ = store.decide(fingerprint: "aa", host: "example.org", port: 4871)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "garbage")
    }

    func testRefusalExplanationSaysWhatToDo() {
        let lines = TrustStore.refusalExplanation(host: "example.org", port: 4871, shown: "bb", recorded: "aa",
                                                  postQuantum: false, file: "/home/ana/.config/wire/known_servers.json")
        let text = lines.joined(separator: "\n")
        XCTAssertTrue(text.contains("recorded: aa"))
        XCTAssertTrue(text.contains("shown:    bb"))
        XCTAssertTrue(text.contains("\"example.org:4871\""))
        XCTAssertTrue(text.contains("/home/ana/.config/wire/known_servers.json"))
        let none = TrustStore.refusalExplanation(host: "h", port: 1, shown: "", recorded: "aa", postQuantum: true, file: "f")
        XCTAssertTrue(none.joined().contains("(none)"))
        XCTAssertTrue(none[0].contains("post-quantum"))
    }
}
