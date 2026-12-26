import XCTest
@testable import WireCore

final class SearchTests: XCTestCase {
    private func connected(in directory: String = "/Docs") -> Harness {
        let harness = Harness()
        harness.connect()
        harness.type("/files \(directory)")
        harness.engine.receive(.fileList(FileEntry(path: "/Docs/a.txt", kind: .file, size: 1)))
        harness.engine.receive(.fileListDone(path: directory, available: 0))
        harness.requests.removeAll()
        harness.printed.removeAll()
        return harness
    }

    func testWhereASearchLooks() {
        XCTAssertEqual(CommandParser.parse("/search annual report"), .command(.search(folder: nil, query: "annual report")))
        XCTAssertEqual(CommandParser.parse("/search . report"), .command(.search(folder: ".", query: "report")))
        XCTAssertEqual(CommandParser.parse("/find /Docs report 2026"), .command(.search(folder: "/Docs", query: "report 2026")))
        XCTAssertEqual(CommandParser.parse("/search \"/My Docs\" report"), .command(.search(folder: "/My Docs", query: "report")))
        XCTAssertEqual(CommandParser.parse("/search .hidden"), .command(.search(folder: nil, query: ".hidden")))
        for line in ["/search", "/search .", "/search /Docs"] {
            guard case .invalid = CommandParser.parse(line) else { return XCTFail(line) }
        }
    }

    func testTheFolderIsThatShownOrTheOneGiven() {
        let harness = connected()
        harness.type("/search report")
        harness.type("/search . report")
        harness.type("/search ./Old report")
        harness.type("/search .. report")
        harness.type("/search /Music/ report")
        XCTAssertEqual(harness.requests, [.search(1, query: "report", folder: nil), .search(2, query: "report", folder: "/Docs"),
                                          .search(3, query: "report", folder: "/Docs/Old"), .search(4, query: "report", folder: nil),
                                          .search(5, query: "report", folder: "/Music")])
    }

    func testTheResultIsAListOneCanUse() {
        let harness = connected()
        harness.type("/search . report")
        harness.engine.receive(.fileFound(search: 1, FileEntry(path: "/Docs/b/report.pdf", kind: .file, size: 1500)))
        harness.engine.receive(.fileFound(search: 1, FileEntry(path: "/Docs/Reports", kind: .directory, itemCount: 2)))
        harness.engine.receive(.searchDone(search: 1, limit: nil))
        XCTAssertEqual(harness.printed, [
            "[files] == Search: \"report\" in /Docs and its subfolders",
            "[files]    1  file        1.5 KB  /Docs/b/report.pdf",
            "[files]    2  dir        2 items  /Docs/Reports/",
            "[files] ",
            "[files] 2 results. Type a number to open; /get <number> downloads; /files goes back to /Docs."
        ])
        XCTAssertTrue(harness.engine.titleText.hasSuffix("search: \"report\" in /Docs and its subfolders"))
        XCTAssertEqual(harness.engine.fileCompletions(for: "re"), [], "a name alone would not lead there")
        harness.requests.removeAll()
        harness.type("/get 1")
        harness.type("2")
        XCTAssertEqual(harness.requests, [.download(remote: "/Docs/b/report.pdf", local: nil, size: 1500), .listDirectory("/Docs/Reports")])
        harness.type("/files")
        XCTAssertEqual(harness.requests.last, .listDirectory("/Docs"), "back to the folder that was shown")
        harness.engine.receive(.fileListDone(path: "/Docs", available: 0))
        XCTAssertTrue(harness.engine.titleText.hasSuffix("files: /Docs"))
    }

    func testTheLimitIsSaid() {
        let harness = connected()
        harness.type("/search report")
        harness.engine.receive(.searchDone(search: 1, limit: .reached))
        XCTAssertTrue(harness.printed.contains("[files] !! Incomplete: the server gives 1000 results at most. Say more, or search in a folder."))
        harness.type("/search . report")
        harness.engine.receive(.searchDone(search: 2, limit: .reachedElsewhere))
        XCTAssertTrue(harness.printed.contains { $0.contains("Some of this folder may be missing.") })
    }

    func testTheAnswerOfAnOlderSearchIsLeftOut() {
        let harness = connected()
        harness.type("/search one")
        harness.engine.receive(.fileFound(search: 1, FileEntry(path: "/one", kind: .file)))
        harness.type("/search two")
        harness.engine.receive(.fileFound(search: 1, FileEntry(path: "/one more", kind: .file)))
        harness.engine.receive(.searchDone(search: 1, limit: nil))
        XCTAssertEqual(harness.printed, [])
        harness.engine.receive(.fileFound(search: 2, FileEntry(path: "/two", kind: .file)))
        harness.engine.receive(.searchDone(search: 2, limit: nil))
        XCTAssertEqual(harness.engine.entries.map { $0.path }, ["/two"])
        // A folder asked for since wins over a search still going on.
        harness.type("/search three")
        harness.type("/files /")
        harness.engine.receive(.fileFound(search: 3, FileEntry(path: "/three", kind: .file)))
        harness.engine.receive(.searchDone(search: 3, limit: nil))
        harness.engine.receive(.fileListDone(path: "/", available: 0))
        XCTAssertEqual(harness.engine.entries, [])
        XCTAssertTrue(harness.engine.titleText.hasSuffix("files: /"))
    }
}
