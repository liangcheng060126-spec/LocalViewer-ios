import XCTest
@testable import ReaderCore

final class TransferAndRangeTests: XCTestCase {
    private func check(_ range: Range<Int64> = 0..<10, status: Int = 206, header: String? = "bytes 0-9/20", count: Int = 10, total: Int64? = 20, validator: String? = "v1", expected: String? = "v1") throws {
        try HTTPRangeRules.validate(status: status, contentRange: header, requested: range, count: count, total: total, validator: validator, expected: expected)
    }
    func testRangeHalfOpenHeader() throws { XCTAssertEqual(try HTTPRangeRules.header(0..<10), "bytes=0-9") }
    func testRangeOverFourGiB() throws {
        XCTAssertEqual(try HTTPRangeRules.header(4_294_967_296..<4_294_967_306), "bytes=4294967296-4294967305")
        try check(4_294_967_296..<4_294_967_306, header: "bytes 4294967296-4294967305/4294967320", total: 4_294_967_320)
    }
    func testRangeRejectsEmptyNegativeAndUnbounded() {
        XCTAssertThrowsError(try HTTPRangeRules.header(0..<0)); XCTAssertThrowsError(try HTTPRangeRules.header(-1..<2)); XCTAssertThrowsError(try HTTPRangeRules.header(0..<Int64.max))
    }
    func testValidRangeResponse() throws { try check() }
    func testFinalTruncatedRangeValid() throws { try check(15..<25, header: "bytes 15-19/20", count: 5) }
    func testIgnoredRangeRejected() { XCTAssertThrowsError(try check(status: 200)) }
    func testUnsatisfiableRangeRejected() { XCTAssertThrowsError(try check(status: 416)) }
    func testWrongRangeStartEndTotalAndLengthRejected() {
        for header in ["bytes 1-10/20", "bytes 0-8/20", "bytes 0-9/9", "bytes 0-9/21", "items 0-9/20", "bytes */20"] { XCTAssertThrowsError(try check(header: header), header) }
        XCTAssertThrowsError(try check(count: 9))
    }
    func testRangeMissingAndChangedValidatorRejected() {
        XCTAssertThrowsError(try check(validator: "v2")); XCTAssertThrowsError(try check(validator: nil)); XCTAssertThrowsError(try check(header: nil))
    }
    func testQueueLifecycle() throws {
        var state = TransferState.queued
        for (event, expected) in [(TransferEvent.start, TransferState.running), (.pause, .paused), (.resume, .queued), (.start, .running), (.complete, .completed)] {
            state = try TransferRules.applying(event, to: state); XCTAssertEqual(state, expected)
        }
    }
    func testRelaunchNeverAutomaticallyReplaysTransfers() {
        for state in TransferState.allCases { XCTAssertEqual(TransferRules.restoredState(state), state.terminal ? state : .paused) }
    }
    func testUploadStagingIsStableAndScopedToItsDestinationDirectory() throws {
        let id = UUID(); let path = try TransferRules.uploadStagingPath("books/new.cbz", operationID: id)
        XCTAssertEqual(path, "books/.localviewer-upload-" + id.uuidString)
        XCTAssertEqual(try TransferRules.uploadStagingPath("books/new.cbz", operationID: id), path)
        XCTAssertThrowsError(try TransferRules.uploadStagingPath("../new.cbz", operationID: id))
    }
    func testQueueFailureRetry() throws {
        XCTAssertEqual(try TransferRules.applying(.fail, to: .running), .failed)
        XCTAssertEqual(try TransferRules.applying(.retry, to: .failed), .queued)
    }
    func testQueueCancellationFromEveryPendingState() throws {
        for state in [TransferState.queued, .running, .paused, .failed] { XCTAssertEqual(try TransferRules.applying(.cancel, to: state), .cancelled) }
    }
    func testQueueTerminalCannotRestartOrCompleteTwice() {
        for state in [TransferState.cancelled, .completed] {
            for event in [TransferEvent.start, .resume, .retry, .complete, .cancel] { XCTAssertThrowsError(try TransferRules.applying(event, to: state)) }
        }
    }
    func testQueueInvalidTransitionsRejected() {
        XCTAssertThrowsError(try TransferRules.applying(.complete, to: .queued)); XCTAssertThrowsError(try TransferRules.applying(.resume, to: .running)); XCTAssertThrowsError(try TransferRules.applying(.start, to: .paused))
    }
    func testQueuePerSourceAndGlobalConcurrency() {
        let a = UUID(), b = UUID()
        XCTAssertFalse(TransferRules.mayStart(source: a, running: [a, a], sourceLimit: 2))
        XCTAssertTrue(TransferRules.mayStart(source: b, running: [a, a], sourceLimit: 2))
        XCTAssertFalse(TransferRules.mayStart(source: b, running: [a, a, a, a], sourceLimit: 8))
    }
    func testDownloadConfirmationThresholds() {
        var entry = RemoteEntry(id: "a", title: "A", path: "a.cbz", kind: .archive, size: 128 * 1024 * 1024)
        XCTAssertFalse(TransferRules.requiresConfirmation(entry)); entry.size += 1; XCTAssertTrue(TransferRules.requiresConfirmation(entry))
        entry.kind = .pdf; entry.size = 101 * 1024 * 1024; XCTAssertTrue(TransferRules.requiresConfirmation(entry)); entry.size = 0; XCTAssertTrue(TransferRules.requiresConfirmation(entry))
    }
    func testSandboxFilenameCannotEscape() {
        XCTAssertEqual(TransferRules.safeFilename("../../book.pdf", fallback: "download"), "book.pdf")
        for name in ["", "..", "a\\b", "nul\0file"] { XCTAssertEqual(TransferRules.safeFilename(name, fallback: "download"), "download") }
    }
}
