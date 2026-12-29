import Foundation
import XCTest
@testable import ReaderCore

private actor GalleryTestReader {
    private var reads: [CheckedContinuation<Int, Error>] = []
    private var starts: [(Int, CheckedContinuation<Void, Never>)] = []
    func read() async throws -> Int {
        try await withCheckedThrowingContinuation { continuation in
            reads.append(continuation)
            let ready = starts.filter { $0.0 <= reads.count }; starts.removeAll { $0.0 <= reads.count }
            ready.forEach { $0.1.resume() }
        }
    }
    func started(_ count: Int) async {
        if reads.count >= count { return }
        await withCheckedContinuation { starts.append((count, $0)) }
    }
    func finish(_ index: Int, result: Result<Int, Error>) { reads[index].resume(with: result) }
    var count: Int { reads.count }
}

private extension GalleryRequests {
    func subscriberCount(key: String, atLeast: Int) async throws {
        for _ in 0..<100_000 {
            if subscriptionCount(key: key) >= atLeast { return }
            await Task.yield()
        }
        throw DocumentError.unavailable
    }
}

final class GalleryPersistenceTests: XCTestCase {
    private let source = UUID(uuidString: "2CA18862-93D0-4BEA-818A-30CC39208BE6")!
    private func id(_ path: String = "folder", kind: SourceKind = .webDAV) throws -> ResourceID { try GalleryRules.key(source: source, kind: kind, directory: path) }
    private func item(kind: SourceKind = .webDAV) throws -> MediaItem {
        MediaItem(location: ResourceLocation(resource: try id(kind: kind), relativePath: "folder"), title: "Folder", kind: .gallery, sourceKind: kind, size: 0, modified: .distantPast, capabilities: [.read])
    }
    private func begin(_ index: MediaIndex, item: MediaItem) async throws -> UUID {
        let value = try await index.beginGallery(item); return try XCTUnwrap(value)
    }
    private func root() throws -> URL {
        let value = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: value, withIntermediateDirectories: true); return value
    }
    func testStableKeysRootCaseSensitivityAndSourceIsolation() throws {
        XCTAssertEqual(try id(), try id()); XCTAssertNotEqual(try id("Folder"), try id("folder"))
        XCTAssertEqual(try id("", kind: .smb).objectID, "gallery:v1:smb:")
        XCTAssertEqual(try GalleryRules.parse(id("", kind: .files)).directory, "")
        XCTAssertNotEqual(try id(), try GalleryRules.key(source: UUID(), kind: .webDAV, directory: "folder"))
    }
    func testStrictGalleryKeysRejectTraversalURLsQueriesAndControlCharacters() {
        for path in ["../x", "a/../b", "/abs", "a//b", "a/./b", "https://host/x", "x?token=y", "x#fragment", "a\\b", "x\0y", "x\ny", "a%2fb", String(repeating: "x", count: 8192)] {
            XCTAssertThrowsError(try id(path), path)
        }
    }
    func testParserRejectsUnknownVersionsProtocolsAndImportedSource() {
        for key in ["gallery:v2:webDAV:x", "gallery:v1:unknown:x", "gallery:v1:imported:x", "gallery:v1:webDAV:../x", "gallery:v1:files:/x", "gallery:v1:smb:a:b", "gallery:v1:opds:relative", "gallery:v1:plex:admin/unsafe"] {
            XCTAssertThrowsError(try GalleryRules.parse(ResourceID(sourceID: source, objectID: key)))
        }
        XCTAssertThrowsError(try GalleryRules.key(source: ResourceID.importedSource, kind: .files, directory: ""))
        XCTAssertThrowsError(try GalleryRules.parse(id(), kind: .smb))
    }
    func testRealGalleryCommitAtomicallyDeduplicatesHistoryAndProgress() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let index = try MediaIndex(root: root, authorization: HistoryAuthorization()), item = try item()
        let token = try await begin(index, item: item)
        try await index.commitGallery(token, sequence: 1, progress: ReadingProgress(realPage: 4, chapterID: "img-v1-anchor"), count: 8)
        try await index.commitGallery(token, sequence: 2, progress: ReadingProgress(realPage: 5, chapterID: "img-v1-next"), count: 8)
        let state = await index.snapshot()
        XCTAssertEqual(state.history.count, 1); XCTAssertEqual(state.progress.count, 1)
        XCTAssertEqual(state.progress.first?.progress.reading.realPage, 5); XCTAssertFalse(state.history[0].directory)
        XCTAssertTrue(state.externalItems.isEmpty); XCTAssertTrue(state.favorites.isEmpty)
        XCTAssertEqual(try state.validated(), state)
    }
    func testCommitSequenceAndEndedSessionRejectLateWrites() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let index = try MediaIndex(root: root, authorization: HistoryAuthorization())
        let token = try await begin(index, item: item())
        try await index.commitGallery(token, sequence: 2, progress: ReadingProgress(realPage: 4), count: 8)
        try await index.commitGallery(token, sequence: 1, progress: ReadingProgress(realPage: 0), count: 8)
        await index.endGallery(token)
        try await index.commitGallery(token, sequence: 3, progress: ReadingProgress(realPage: 7), count: 8)
        let state = await index.snapshot(); XCTAssertEqual(state.progress[0].progress.reading.realPage, 4)
    }
    func testPolicyMasterCategoryProtocolAndSpecificSourceBlockSessions() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let index = try MediaIndex(root: root, authorization: HistoryAuthorization()), item = try item()
        var policies = [HistoryPolicy]()
        var disabled = HistoryPolicy(); disabled.enabled = false; policies.append(disabled)
        var category = HistoryPolicy(); category.enabledMask &= ~(1 << HistoryCategory.galleries.rawValue); policies.append(category)
        var protocolPolicy = HistoryPolicy(); protocolPolicy.excludedSources = [.webDAV]; policies.append(protocolPolicy)
        var sourcePolicy = HistoryPolicy(); sourcePolicy.excludedSourceIDs = [source]; policies.append(sourcePolicy)
        for policy in policies { try await index.setPolicy(policy); let token = try await index.beginGallery(item); XCTAssertNil(token) }
        let state = await index.snapshot(); XCTAssertTrue(state.history.isEmpty); XCTAssertTrue(state.progress.isEmpty)
    }
    func testHiddenAndTrashedGallerySessionsBlocked() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let index = try MediaIndex(root: root, authorization: HistoryAuthorization())
        var hidden = try item(); hidden.hidden = true; let a = try await index.beginGallery(hidden); XCTAssertNil(a)
        hidden.hidden = false; hidden.trashed = true; let b = try await index.beginGallery(hidden); XCTAssertNil(b)
    }
    func testOffThenOnCannotResurrectOldAuthorizedCallback() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let authorization = HistoryAuthorization(), index = try MediaIndex(root: root, authorization: authorization)
        let token = try await begin(index, item: item())
        var off = HistoryPolicy(); off.enabled = false
        authorization.set(off); authorization.set(HistoryPolicy())
        try await index.commitGallery(token, sequence: 1, progress: ReadingProgress(realPage: 4), count: 8)
        let state = await index.snapshot(); XCTAssertTrue(state.history.isEmpty); XCTAssertTrue(state.progress.isEmpty)
    }
    func testClearHistoryInvalidatesLateCommitButPreservesProgressPartition() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let index = try MediaIndex(root: root, authorization: HistoryAuthorization())
        let token = try await begin(index, item: item())
        try await index.commitGallery(token, sequence: 1, progress: ReadingProgress(realPage: 4), count: 8)
        try await index.clearHistory()
        try await index.commitGallery(token, sequence: 2, progress: ReadingProgress(realPage: 7), count: 8)
        let state = await index.snapshot(); XCTAssertTrue(state.history.isEmpty); XCTAssertEqual(state.progress[0].progress.reading.realPage, 4)
    }
    func testSourceInvalidationAndRestoreFreezeInvalidateOldSessions() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let index = try MediaIndex(root: root, authorization: HistoryAuthorization())
        let token = try await begin(index, item: item())
        await index.invalidateGalleries(source: source)
        try await index.commitGallery(token, sequence: 1, progress: ReadingProgress(realPage: 2), count: 8)
        let other = try await begin(index, item: item())
        await index.freeze(true); await index.freeze(false)
        try await index.commitGallery(other, sequence: 1, progress: ReadingProgress(realPage: 3), count: 8)
        let state = await index.snapshot(); XCTAssertTrue(state.history.isEmpty)
    }
    func testFilesRequireAvailableSourceAndRevocationBlocksCommit() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let index = try MediaIndex(root: root, authorization: HistoryAuthorization()), item = try item(kind: .files)
        let absent = try await index.beginGallery(item); XCTAssertNil(absent)
        var local = LocalSource(id: source, name: "Files", bookmark: Data(), availability: .available, libraryRole: true)
        try await index.setSource(local, items: [])
        let token = try await begin(index, item: item)
        local.availability = .revoked; try await index.setSource(local, items: nil)
        try await index.commitGallery(token, sequence: 1, progress: ReadingProgress(realPage: 0), count: 1)
        let state = await index.snapshot(); XCTAssertTrue(state.progress.isEmpty)
    }
    func testGalleryBackupSchemaOneRoundTripsAndPartitions() throws {
        var payload = BackupPayload(); payload.selection.history = true
        payload.catalog.history = [HistoryEntry(id: try id(), date: Date(timeIntervalSince1970: 1), directory: false)]
        payload.catalog.progress = [CatalogProgress(id: try id(), progress: MediaProgress(reading: ReadingProgress(realPage: 4, pageFraction: 0.2, chapterID: "img-v1-anchor"), pageCount: 8))]
        let bytes = try BackupArchive.encode(payload), decoded = try BackupArchive.decode(bytes)
        XCTAssertEqual(decoded, payload.selected(payload.selection)); XCTAssertEqual(decoded.schemaVersion, 1)
        var selection = payload.selection; selection.history = false
        let progressOnly = payload.selected(selection); XCTAssertTrue(progressOnly.catalog.history.isEmpty); XCTAssertEqual(progressOnly.catalog.progress.count, 1)
        selection.history = true; selection.progress = false
        let historyOnly = payload.selected(selection); XCTAssertEqual(historyOnly.catalog.history.count, 1); XCTAssertTrue(historyOnly.catalog.progress.isEmpty)
        for mode in [RestoreMode.merge, .replace] {
            let restored = try RestorePlan.make(current: BackupPayload(), incoming: decoded, mode: mode)
            XCTAssertEqual(restored.catalog.history, decoded.catalog.history); XCTAssertEqual(restored.catalog.progress, decoded.catalog.progress)
        }
    }
    func testBackupRejectsMalformedGalleryAndOutOfBoundsPage() throws {
        var payload = BackupPayload(); payload.selection.history = true
        payload.catalog.history = [HistoryEntry(id: ResourceID(sourceID: source, objectID: "gallery:v1:webDAV:../secret"), date: Date(), directory: false)]
        XCTAssertThrowsError(try BackupArchive.encode(payload))
        payload.catalog.history = []; payload.catalog.progress = [CatalogProgress(id: try id(), progress: MediaProgress(reading: ReadingProgress(realPage: 8), pageCount: 8))]
        XCTAssertThrowsError(try BackupValidation.validate(payload, encrypted: false))
    }
    func testOldBackupWithoutAnchorRetainsPageNumber() throws {
        let pages = (0..<8).map { GalleryPage(id: String($0), name: String($0), size: 1, modified: .distantPast, originalIndex: $0) }
        let plan = try GalleryRules.plan(pages, order: .server, saved: ReadingProgress(realPage: 4))
        XCTAssertEqual(plan.startIndex, 4)
    }
    func testSynthesizedGalleryCannotExposeUnfulfillableSelectionActions() throws {
        for action in SelectionAction.allCases { XCTAssertFalse(SelectionRules.permits(action, item: try item())) }
    }
    func testSameKeySubscribersShareOnePhysicalRead() async throws {
        let requests = GalleryRequests<Int>(), reader = GalleryTestReader(), source = source
        let first = Task { try await requests.value(key: "same", source: source, limit: 2, priority: .visible) { try await reader.read() } }
        await reader.started(1)
        let second = Task { try await requests.value(key: "same", source: source, limit: 2, priority: .action) { try await reader.read() } }
        // A barrier on the scheduler ensures the second subscription is registered.
        try await requests.subscriberCount(key: "same", atLeast: 2)
        await reader.finish(0, result: .success(42))
        let a = try await first.value, b = try await second.value, count = await reader.count
        XCTAssertEqual(a, 42); XCTAssertEqual(b, 42); XCTAssertEqual(count, 1)
    }
    func testCancelOneSubscriberDoesNotCancelTheOther() async throws {
        let requests = GalleryRequests<Int>(), reader = GalleryTestReader(), source = source
        let first = Task { try await requests.value(key: "same", source: source, limit: 2, priority: .visible) { try await reader.read() } }
        await reader.started(1)
        let second = Task { try await requests.value(key: "same", source: source, limit: 2, priority: .action) { try await reader.read() } }
        try await requests.subscriberCount(key: "same", atLeast: 2); first.cancel()
        do { _ = try await first.value; XCTFail("cancelled subscriber succeeded") } catch is CancellationError {} catch { XCTFail("unexpected cancellation error") }
        await reader.finish(0, result: .success(7)); let value = try await second.value
        XCTAssertEqual(value, 7); let count = await reader.count; XCTAssertEqual(count, 1)
    }
    func testLastCancellationAndOldCompletionCannotDeleteNewRetry() async throws {
        let requests = GalleryRequests<Int>(), reader = GalleryTestReader(), source = source
        let first = Task { try await requests.value(key: "same", source: source, limit: 2, priority: .visible) { try await reader.read() } }
        await reader.started(1); first.cancel(); _ = await first.result
        let second = Task { try await requests.value(key: "same", source: source, limit: 2, priority: .visible) { try await reader.read() } }
        await reader.started(2); await reader.finish(0, result: .success(1)); await reader.finish(1, result: .success(2))
        let value = try await second.value; XCTAssertEqual(value, 2)
    }
    func testCancellationBeforeRegistrationNeverStartsReader() async throws {
        let requests = GalleryRequests<Int>(), reader = GalleryTestReader(), source = source
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await requests.value(key: "cancelled", source: source, limit: 2, priority: .visible) { try await reader.read() }
        }
        do { _ = try await task.value; XCTFail("must cancel") } catch is CancellationError {} catch { XCTFail("unexpected error") }
        let count = await reader.count; XCTAssertEqual(count, 0)
    }
    func testFailureCanRetrySameKey() async throws {
        let requests = GalleryRequests<Int>(), reader = GalleryTestReader(), source = source
        let first = Task { try await requests.value(key: "same", source: source, limit: 1, priority: .visible) { try await reader.read() } }
        await reader.started(1); await reader.finish(0, result: .failure(NetworkFailure.offline)); _ = await first.result
        let second = Task { try await requests.value(key: "same", source: source, limit: 1, priority: .visible) { try await reader.read() } }
        await reader.started(2); await reader.finish(1, result: .success(8)); let value = try await second.value; XCTAssertEqual(value, 8)
    }
    func testInvalidatedSourceRejectsOldResultAndNewSourceIsIndependent() async throws {
        let requests = GalleryRequests<Int>(), reader = GalleryTestReader(), source = source
        let first = Task { try await requests.value(key: "old-epoch", source: source, limit: 1, priority: .visible) { try await reader.read() } }
        await reader.started(1); await requests.invalidate(source: source)
        let failed = await first.result; if case .success = failed { XCTFail("old epoch delivered") }
        let second = Task { try await requests.value(key: "new-epoch", source: UUID(), limit: 1, priority: .visible) { try await reader.read() } }
        await reader.started(2); await reader.finish(0, result: .success(1)); await reader.finish(1, result: .success(9))
        let value = try await second.value; XCTAssertEqual(value, 9)
    }
    func testSMBStyleSingleSlotWaitsForPhysicalReadCompletion() async throws {
        let requests = GalleryRequests<Int>(), reader = GalleryTestReader(), source = source
        let first = Task { try await requests.value(key: "1", source: source, limit: 1, priority: .visible) { try await reader.read() } }
        await reader.started(1)
        let second = Task { try await requests.value(key: "2", source: source, limit: 1, priority: .visible) { try await reader.read() } }
        try await requests.subscriberCount(key: "2", atLeast: 1)
        let before = await reader.count; XCTAssertEqual(before, 1)
        await reader.finish(0, result: .success(1)); await reader.started(2); await reader.finish(1, result: .success(2))
        let a = try await first.value, b = try await second.value; XCTAssertEqual(a + b, 3)
    }
    func testBackgroundRequestsUseOnlyOneSlot() async throws {
        let requests = GalleryRequests<Int>(), reader = GalleryTestReader()
        let first = Task { try await requests.value(key: "a", source: UUID(), limit: 2, priority: .thumbnail) { try await reader.read() } }
        await reader.started(1)
        let second = Task { try await requests.value(key: "b", source: UUID(), limit: 2, priority: .thumbnail) { try await reader.read() } }
        try await requests.subscriberCount(key: "b", atLeast: 1)
        let before = await reader.count; XCTAssertEqual(before, 1)
        await reader.finish(0, result: .success(1)); await reader.started(2); await reader.finish(1, result: .success(2))
        let a = try await first.value, b = try await second.value; XCTAssertEqual(a + b, 3)
    }
    func testQueuedVisiblePagePrecedesQueuedThumbnail() async throws {
        let requests = GalleryRequests<Int>(), reader = GalleryTestReader(), source = source
        let first = Task { try await requests.value(key: "1", source: source, limit: 2, priority: .visible) { try await reader.read() } }
        await reader.started(1)
        let second = Task { try await requests.value(key: "2", source: source, limit: 2, priority: .visible) { try await reader.read() } }
        await reader.started(2)
        let thumbnail = Task { try await requests.value(key: "thumb", source: source, limit: 2, priority: .thumbnail) { _ = try await reader.read(); return 40 } }
        try await requests.subscriberCount(key: "thumb", atLeast: 1)
        let visible = Task { try await requests.value(key: "visible", source: source, limit: 2, priority: .visible) { _ = try await reader.read(); return 30 } }
        try await requests.subscriberCount(key: "visible", atLeast: 1)
        await reader.finish(0, result: .success(1)); await reader.started(3)
        await reader.finish(2, result: .success(3)); let value = try await visible.value; XCTAssertEqual(value, 30)
        await reader.started(4); await reader.finish(3, result: .success(4)); await reader.finish(1, result: .success(2))
        _ = try await first.value; _ = try await second.value; let thumb = try await thumbnail.value; XCTAssertEqual(thumb, 40)
    }
    func testGlobalPhysicalReadLimitIsThree() async throws {
        let requests = GalleryRequests<Int>(), reader = GalleryTestReader()
        var tasks: [Task<Int, Error>] = []
        for i in 0..<4 {
            tasks.append(Task { try await requests.value(key: String(i), source: UUID(), limit: 2, priority: .visible) { try await reader.read() } })
            try await requests.subscriberCount(key: String(i), atLeast: 1)
        }
        await reader.started(3); let before = await reader.count; XCTAssertEqual(before, 3)
        await reader.finish(0, result: .success(0)); await reader.started(4)
        for i in 1..<4 { await reader.finish(i, result: .success(i)) }
        var total = 0; for task in tasks { total += try await task.value }; XCTAssertEqual(total, 6)
    }
    func testCacheHistoryPermitCannotReviveAfterPrivacyToggle() throws {
        let gate = HistoryAuthorization(), permit = GalleryHistoryPermit(gate, item: try item())
        XCTAssertTrue(permit.permits)
        var policy = HistoryPolicy(); policy.excludedSourceIDs = [source]; gate.set(policy)
        XCTAssertFalse(permit.permits); gate.set(HistoryPolicy()); XCTAssertFalse(permit.permits)
        XCTAssertTrue(GalleryHistoryPermit(gate, item: try item()).permits)
        var hidden = try item(); hidden.hidden = true; XCTAssertFalse(GalleryHistoryPermit(gate, item: hidden).permits)
    }
    func testGalleryFailuresDoNotExpandRuntimeDiagnosticWhitelist() throws {
        let diagnostics = RuntimeDiagnostics()
        var source = NetworkSource(); source.name = "PRIVATE-GALLERY-NAME"; source.address = "https://private-gallery.invalid"; source.id = self.source
        diagnostics.record(subsystem: .network, action: .read, phase: .decode, outcome: .fail, failureCode: .documentCorrupt, httpStatus: 200, osErrorCode: 2, endpoint: source.diagnosticEndpoint)
        let report = diagnostics.snapshot(), json = try report.json()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let events = try XCTUnwrap(object["events"] as? [[String: Any]])
        XCTAssertEqual(events[0].count, 14)
        for sentinel in [source.name, source.address, source.id.uuidString, "005.jpg", "img-v1-", "EXIF-PRIVATE"] { XCTAssertFalse(json.contains(sentinel)) }
    }
}
