import XCTest
@testable import WireCore

final class CancelTests: XCTestCase {
    private func transfer(_ id: Int, _ name: String, _ state: TransferProgress.State, done: UInt64 = 0,
                          _ direction: TransferProgress.Direction = .download) -> ServerEvent {
        .transfer(TransferProgress(id: id, direction: direction, name: name, done: done, total: 4_000, state: state))
    }

    func testCancellingTheOnlyTransfer() {
        let harness = Harness()
        harness.connect()
        harness.type("/cancel")
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] !! No transfer is running or waiting.")
        harness.engine.receive(transfer(1, "old.bin", .finished))
        harness.engine.receive(transfer(2, "big.bin", .queued(position: 1)))
        harness.type("/cancel")
        XCTAssertEqual(harness.requests, [.cancelTransfer(2)])
        harness.engine.receive(transfer(2, "big.bin", .cancelled))
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] -- get big.bin: cancelled before it began")
        XCTAssertNil(harness.engine.activeTransfer)
        harness.engine.receive(transfer(3, "notes.txt", .cancelled, done: 1_000, .upload))
        XCTAssertEqual(harness.lastPrinted, "[#Public Chat] -- put notes.txt: cancelled; /put again resumes it")
    }

    func testWithSeveralTransfersOneMustBeChosen() {
        let harness = Harness()
        harness.connect()
        harness.engine.receive(transfer(1, "a.bin", .running, done: 1_000))
        harness.engine.receive(transfer(2, "My film.mov", .queued(position: 1)))
        harness.engine.receive(transfer(3, "a.bin", .queued(position: 2), .upload))
        harness.printed.removeAll()
        harness.type("/cancel")
        XCTAssertEqual(harness.requests, [])
        XCTAssertEqual(harness.printed.count, 4)
        XCTAssertEqual(harness.printed[2], "[#Public Chat] --    2  get My film.mov: queued at position 1")
        harness.type("/cancel a.bin")
        XCTAssertEqual(harness.requests, [], "two have this name")
        harness.type("/cancel nothing")
        XCTAssertTrue(harness.lastPrinted.contains("!! No transfer running or waiting is called \"nothing\""))
        harness.type("/cancel \"my film.mov\"")
        harness.type("/cancel 3")
        XCTAssertEqual(harness.requests, [.cancelTransfer(2), .cancelTransfer(3)])
        harness.requests.removeAll()
        harness.type("/cancel all")
        XCTAssertEqual(harness.requests, [.cancelTransfer(1), .cancelTransfer(2), .cancelTransfer(3)])
    }
}
