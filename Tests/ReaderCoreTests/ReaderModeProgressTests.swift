import XCTest
@testable import ReaderCore

final class ReaderModeProgressTests: XCTestCase {
    func testLegacyEPUBPathProgressMovesOutOfDefaultsAfterDurableWrite() throws {
        try BackupTestFixtures.root { root in
            let name = "LocalViewer.EPUBMigration." + UUID().uuidString, key = "epub_progress_true_" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
            let position = ReadingProgress(realPage: 3, chapterID: "OPS/chapter.xhtml", chapterOffset: 40)
            defaults.set(try JSONEncoder().encode(position), forKey: key)
            let store = try ReaderModeProgressStore(root: root, defaults: defaults)
            XCTAssertEqual(store.values[key], position); XCTAssertNil(defaults.object(forKey: key))
            XCTAssertEqual(try ReaderModeProgressStore(root: root, defaults: defaults).values, store.values)
            XCTAssertFalse(BackupPreferences.accepts(key))
        }
    }
    func testFailedLegacyProgressMigrationRetainsOriginalDefaultAndFileBytes() throws {
        try BackupTestFixtures.root { root in
            let name = "LocalViewer.EPUBMigrationFailure." + UUID().uuidString, key = "epub_progress_false_" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
            let bytes = Data("{invalid".utf8); defaults.set(bytes, forKey: key)
            XCTAssertThrowsError(try ReaderModeProgressStore(root: root, defaults: defaults))
            XCTAssertEqual(defaults.data(forKey: key), bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(ReaderModeProgressStore.filename).path))
        }
    }
    func testProgressOnlyRestoreKeepsSettingsAndRestoresBothModeAnchors() throws {
        let current = BackupTestFixtures.payload(); var incoming = current
        incoming.books[0].progress.realPage = 8
        incoming.readerModeProgress = ["epub_progress_false_" + incoming.books[0].id.uuidString: ReadingProgress(realPage: 1, chapterID: "OPS/chapter.xhtml")]
        var options = BackupSelection(); options.settings = false; options.library = false; options.history = false; options.favorites = false; options.sources = false; options.music = false
        let result = try RestorePlan.make(current: current, incoming: incoming.selected(options), mode: .replace)
        XCTAssertEqual(result.preferences, current.preferences); XCTAssertEqual(result.readerModeProgress, incoming.readerModeProgress)
        XCTAssertEqual(result.books[0].id, current.books[0].id); XCTAssertEqual(result.books[0].title, current.books[0].title)
        XCTAssertEqual(result.books[0].progress.realPage, 8)
    }
}
