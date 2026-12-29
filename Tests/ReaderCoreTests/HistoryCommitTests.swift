import XCTest
@testable import ReaderCore

final class HistoryCommitTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); return root
    }
    private func item(_ kind: MediaKind, source: SourceKind) -> MediaItem {
        MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: UUID(), objectID: "synthetic"), relativePath: "synthetic"), title: "Synthetic", kind: kind, sourceKind: source, size: 0, modified: .distantPast, capabilities: .localReadOnly)
    }
    func testRealCatalogMasterSwitchBlocksAllDurableHistoryPlaybackAndSearchWrites() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let gate = HistoryAuthorization(), index = try MediaIndex(root: root, authorization: gate)
        var policy = HistoryPolicy(); policy.enabled = false; try await index.setPolicy(policy)
        for source in SourceKind.allCases {
            for kind in MediaKind.allCases {
                let value = item(kind, source: source)
                try await index.record(value)
                if [.audio, .video, .playlist].contains(kind) { try await index.savePlayback(value, progress: MediaProgress(playbackMilliseconds: 1000, durationMilliseconds: 2000)) }
            }
        }
        try await index.search("PRIVATE-SEARCH-SENTINEL")
        let state = await index.snapshot()
        XCTAssertTrue(state.history.isEmpty); XCTAssertTrue(state.progress.isEmpty); XCTAssertTrue(state.searches.isEmpty)
        let bytes = try Data(contentsOf: root.appendingPathComponent("media-index-v1.json"))
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("PRIVATE-SEARCH-SENTINEL"))
    }
    func testRealCatalogRechecksImmediateGateBeforePolicyPersistence() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let gate = HistoryAuthorization(), index = try MediaIndex(root: root, authorization: gate)
        var policy = HistoryPolicy(); policy.enabled = false; gate.set(policy)
        try await index.record(item(.epub, source: .files)); try await index.search("PRIVATE")
        let state = await index.snapshot(); XCTAssertTrue(state.history.isEmpty); XCTAssertTrue(state.searches.isEmpty)
    }
    func testReadingPositionPersistsWithoutCreatingRecentHistory() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let gate = HistoryAuthorization(), index = try MediaIndex(root: root, authorization: gate)
        var policy = HistoryPolicy(); policy.enabled = false; try await index.setPolicy(policy)
        let book = BackupTestFixtures.book(), progress = MediaProgress(reading: book.progress, pageCount: book.pageCount)
        try await index.saveProgress(.imported(book.id), progress: progress)
        let state = await index.snapshot(); XCTAssertEqual(state.progress.first?.progress, progress); XCTAssertTrue(state.history.isEmpty)
        try LibraryJournal.writeIndex([book], root: root)
        let updated = try LibraryJournal.saveProgress(id: book.id, progress: ReadingProgress(realPage: 7), pageCount: 10, charset: .utf8, books: [book], root: root, recordHistory: false)
        XCTAssertEqual(updated[0].lastRead, book.lastRead); XCTAssertEqual(updated[0].progress.realPage, 7)
    }
    func testRealCatalogSourceAndMediaSwitchesBlockPlexMusic() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let index = try MediaIndex(root: root, authorization: HistoryAuthorization())
        var policy = HistoryPolicy(); policy.enabledMask &= ~(1 << HistoryCategory.music.rawValue); try await index.setPolicy(policy)
        try await index.savePlayback(item(.audio, source: .plex), progress: MediaProgress(playbackMilliseconds: 1000))
        policy = HistoryPolicy(); policy.excludedSources = [.webDAV]; try await index.setPolicy(policy)
        try await index.record(item(.image, source: .webDAV))
        let state = await index.snapshot(); XCTAssertTrue(state.history.isEmpty); XCTAssertTrue(state.progress.isEmpty)
    }
    func testFrozenCatalogRejectsConcurrentWritesAndReloadsCommittedState() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let index = try MediaIndex(root: root, authorization: HistoryAuthorization())
        await index.freeze(true)
        do { try await index.record(item(.image, source: .files)); XCTFail("Frozen writes must fail") } catch {}
        var next = CatalogSnapshot(); next.historyPolicy.enabled = false
        try LibraryJournal.write(next, to: root.appendingPathComponent("media-index-v1.json")); try await index.reload()
        await index.freeze(false); try await index.record(item(.epub, source: .files))
        let state = await index.snapshot(); XCTAssertFalse(state.historyPolicy.enabled); XCTAssertTrue(state.history.isEmpty)
    }
    func testIndividualSourceIDsDoNotDisableOtherServersOfSameKind() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let index = try MediaIndex(root: root, authorization: HistoryAuthorization())
        let blocked = item(.audio, source: .plex), allowed = item(.audio, source: .plex)
        var policy = HistoryPolicy(); policy.excludedSourceIDs = [blocked.id.sourceID]; try await index.setPolicy(policy)
        try await index.savePlayback(blocked, progress: MediaProgress(playbackMilliseconds: 1000))
        try await index.savePlayback(allowed, progress: MediaProgress(playbackMilliseconds: 1000))
        let state = await index.snapshot()
        XCTAssertEqual(state.history.map(\.id), [allowed.id]); XCTAssertEqual(state.progress.map(\.id), [allowed.id])
    }
}
