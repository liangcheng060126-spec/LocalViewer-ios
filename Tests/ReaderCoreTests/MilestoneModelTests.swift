import XCTest
@testable import ReaderCore

enum MediaFixture {
    static func item(_ title: String = "Page 1", kind: MediaKind = .image, source: SourceKind = .imported, namespace: UUID = ResourceID.importedSource, path: String? = nil) -> MediaItem {
        MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: namespace, objectID: path ?? title), relativePath: path ?? title), title: title, kind: kind, sourceKind: source, size: 100, modified: Date(timeIntervalSince1970: 0), capabilities: source == .imported ? .imported : .localReadOnly)
    }
    static func book(_ title: String = "sample") -> Book { Book(id: UUID(), title: title, kind: .image, sourceName: title + ".cbz", fingerprint: "fixture", pageCount: 10, imported: Date(timeIntervalSince1970: 0)) }
}
final class BrowseRulesTests: XCTestCase {
    func testNaturalOrderingAndStableTies() {
        let items = [MediaFixture.item("Page 10"), MediaFixture.item("Page 2"), MediaFixture.item("Page 1")]
        XCTAssertEqual(BrowserRules.sorted(items, preferences: FolderPreferences()).map(\.title), ["Page 1", "Page 2", "Page 10"])
    }
    func testDescendingPerFieldMemory() {
        var p = FolderPreferences(); p.descending["name"] = true
        XCTAssertTrue(p.reversed); p.field = .size; XCTAssertFalse(p.reversed); p.field = .name; XCTAssertTrue(p.reversed)
        XCTAssertEqual(BrowserRules.sorted([MediaFixture.item("2"), MediaFixture.item("10")], preferences: p).map(\.title), ["10", "2"])
    }
    func testDateAndSizeSortUseRealMetadata() {
        var a = MediaFixture.item("z"), b = MediaFixture.item("a"); a.modified = Date(timeIntervalSince1970: 20); b.modified = Date(timeIntervalSince1970: 10); a.size = 1; b.size = 100
        var p = FolderPreferences(); p.field = .date
        XCTAssertEqual(BrowserRules.sorted([a, b], preferences: p).map(\.title), ["a", "z"])
        p.field = .size; XCTAssertEqual(BrowserRules.sorted([a, b], preferences: p).map(\.title), ["z", "a"])
    }
    func testFavoritesAreIndependentlyPinned() {
        let a = MediaFixture.item("1"), b = MediaFixture.item("2")
        XCTAssertEqual(BrowserRules.sorted([a, b], preferences: FolderPreferences(), favorites: [b.id]).first?.id, b.id)
    }
    func testSevenBrowseModesAndDirectories() {
        XCTAssertEqual(BrowseMode.allCases.map(\.rawValue), [0, 1, 2, 3, 4, 5, 6])
        for mode in BrowseMode.allCases { XCTAssertTrue(BrowserRules.accepts(.directory, mode: mode)) }
        XCTAssertTrue(BrowserRules.accepts(.epub, mode: .documents)); XCTAssertFalse(BrowserRules.accepts(.audio, mode: .documents))
        XCTAssertTrue(BrowserRules.accepts(.audio, mode: .music)); XCTAssertFalse(BrowserRules.accepts(.image, mode: .folders))
    }
    func testDirectoryPreferencesNamespace() throws {
        let a = UUID(), b = UUID()
        XCTAssertNotEqual(try FolderPreferences.key(source: a, directory: "books"), try FolderPreferences.key(source: b, directory: "books"))
        XCTAssertNotEqual(try FolderPreferences.key(source: a, directory: "books"), try FolderPreferences.key(source: a, directory: "other"))
        XCTAssertThrowsError(try FolderPreferences.key(source: a, directory: "../escape"))
    }
    func testMediaClassification() {
        XCTAssertEqual(MediaKind.classify("a.EPUB"), .epub); XCTAssertEqual(MediaKind.classify("a.cbz"), .archive)
        XCTAssertEqual(MediaKind.classify("a.mov"), .video); XCTAssertEqual(MediaKind.classify("a.flac"), .audio)
        XCTAssertEqual(MediaKind.classify("a", directory: true), .directory); XCTAssertEqual(MediaKind.classify("a.unknown"), .file)
    }
}
final class HistoryRulesTests: XCTestCase {
    func testDefault504Mask() {
        XCTAssertEqual(HistoryPolicy().defaultMask, 504)
        for kind in [MediaKind.image, .archive, .video, .audio, .file] { XCTAssertTrue(HistoryRules.matches(MediaFixture.item(kind: kind), category: .standard)) }
        for kind in [MediaKind.epub, .text, .pdf] { XCTAssertFalse(HistoryRules.matches(MediaFixture.item(kind: kind), category: .standard)); XCTAssertTrue(HistoryRules.matches(MediaFixture.item(kind: kind), category: .all)) }
    }
    func testSourceCategoryTakesPrecedence() {
        XCTAssertEqual(HistoryRules.category(MediaFixture.item(kind: .text, source: .opds)), .opds)
        XCTAssertEqual(HistoryRules.category(MediaFixture.item(kind: .text, source: .jellyfin)), .servers)
        XCTAssertEqual(HistoryRules.category(MediaFixture.item(kind: .video, source: .navidrome)), .music)
    }
    func testHiddenAndTrashedExcluded() {
        var item = MediaFixture.item(); item.hidden = true; XCTAssertFalse(HistoryRules.matches(item, category: .all))
        item.hidden = false; item.trashed = true; XCTAssertFalse(HistoryRules.matches(item, category: .galleries))
    }
    func testPolicyIsCheckedAtWrite() {
        var policy = HistoryPolicy(); let image = MediaFixture.item()
        XCTAssertTrue(policy.permits(image)); policy.enabled = false; XCTAssertFalse(policy.permits(image))
        policy.enabled = true; policy.enabledMask &= ~(1 << HistoryCategory.galleries.rawValue); XCTAssertFalse(policy.permits(image))
        policy.recordDirectories = false; XCTAssertFalse(policy.permits(MediaFixture.item(kind: .directory)))
    }
    func testSearchAllWordsCaseAndAccents() {
        let item = MediaFixture.item("Café Chapter 20")
        XCTAssertTrue(SearchRules.matches(item, query: "CAFE 20")); XCTAssertFalse(SearchRules.matches(item, query: "21"))
    }
    func testSearchHistoryPrivacyBoundAndDeduplication() {
        XCTAssertEqual(SearchRules.remember("book", in: ["Book", "other"], enabled: true), ["book", "other"])
        XCTAssertEqual(SearchRules.remember("secret", in: ["old"], enabled: false), ["old"])
        XCTAssertEqual(SearchRules.remember("new", in: (0..<80).map(String.init), enabled: true).count, 50)
        XCTAssertEqual(SearchRules.remember("   ", in: ["old"], enabled: true), ["old"])
    }
}
final class SelectionRulesTests: XCTestCase {
    func testReadOnlyNeverMutates() {
        let item = MediaFixture.item(source: .files)
        for action in [SelectionAction.trash, .restore, .delete] { XCTAssertFalse(SelectionRules.permits(action, item: item)) }
        for action in [SelectionAction.favorite, .share, .export] { XCTAssertTrue(SelectionRules.permits(action, item: item)) }
    }
    func testMixedSelectionCountsAndTrashState() {
        let local = MediaFixture.item(), readOnly = MediaFixture.item("remote", source: .files)
        XCTAssertEqual(SelectionRules.eligible(.trash, items: [local, readOnly]).count, 1)
        var trash = local; trash.trashed = true
        XCTAssertTrue(SelectionRules.permits(.restore, item: trash)); XCTAssertTrue(SelectionRules.permits(.delete, item: trash))
        XCTAssertFalse(SelectionRules.permits(.share, item: trash)); XCTAssertFalse(SelectionRules.permits(.trash, item: trash))
    }
    func testForgedRemoteWriteCapabilitiesStillRejected() {
        var item = MediaFixture.item(source: .files); item.capabilities = .imported
        XCTAssertFalse(SelectionRules.permits(.trash, item: item)); item.trashed = true; XCTAssertFalse(SelectionRules.permits(.delete, item: item))
    }
    func testBackendCapabilityRemovalDisablesAction() {
        var item = MediaFixture.item(); item.capabilities = [.read]
        XCTAssertFalse(SelectionRules.permits(.export, item: item)); XCTAssertFalse(SelectionRules.permits(.trash, item: item))
    }
}
final class ThemeRulesTests: XCTestCase {
    func testExactAndroidDefaultShades() {
        XCTAssertEqual(Palette.charcoalMint.id, 22); XCTAssertEqual(Palette.glacierMist.id, 21)
        XCTAssertEqual(Palette.charcoalMint.shades.map(\.hex), [0x2F3E46, 0x354F52, 0x52796F, 0x84A98C, 0xCAD2C5])
        XCTAssertEqual(Palette.glacierMist.shades.map(\.hex), [0x1B232A, 0x2D4A53, 0x86B3C4, 0xD0E4EE, 0xF7FBFF])
    }
    func testDefaultLightRoles() {
        let c = ThemeRules.colors(ThemePersistence.legacyDefault, systemDark: false)
        XCTAssertEqual(c.background.hex, 0xCAD2C5); XCTAssertEqual(c.foreground.hex, 0x2F3E46); XCTAssertEqual(c.accent.hex, 0x354F52); XCTAssertEqual(c.container.hex, 0x84A98C)
    }
    func testColorfulDarkShiftAndOverridePrecedence() {
        var configuration = ThemePersistence.legacyDefault; configuration.amoled = true; configuration.defaultBackground = true
        let c = ThemeRules.colors(configuration, systemDark: true)
        XCTAssertEqual(c.background.hex, 0x2D4A53); XCTAssertEqual(c.foreground.hex, 0xFFFFFF); XCTAssertEqual(c.accent.hex, 0xF7FBFF); XCTAssertEqual(c.secondary.hex, 0xD0E4EE)
    }
    func testAMOLEDPureBlack() {
        var configuration = ThemePersistence.legacyDefault; configuration.colorfulDark = false; configuration.amoled = true
        XCTAssertEqual(ThemeRules.colors(configuration, systemDark: true).background.hex, 0)
    }
    func testSystemAndExplicitModes() {
        var configuration = ThemePersistence.legacyDefault; configuration.mode = .light
        XCTAssertEqual(ThemeRules.colors(configuration, systemDark: true), ThemeRules.colors(configuration, systemDark: false))
        configuration.mode = .dark; XCTAssertEqual(ThemeRules.colors(configuration, systemDark: false).background.hex, 0x2D4A53)
    }
    func testFollowLightAndContainerInterpolation() {
        var configuration = ThemePersistence.legacyDefault; configuration.darkPalette = -1
        let colors = ThemeRules.colors(configuration, systemDark: true)
        XCTAssertEqual(colors.background.hex, 0x354F52); XCTAssertEqual(colors.surfaces.count, 4)
        XCTAssertEqual(colors.surfaces[0], colors.background.mixed(with: Palette.charcoalMint.shades[2], amount: 0.12))
    }
    func testContrastAndClampedMix() {
        XCTAssertEqual(RGB(hex: 0).contrastingText.hex, 0xFFFFFF); XCTAssertEqual(RGB(hex: 0xFFFFFF).contrastingText.hex, 0x0A0A0A)
        XCTAssertEqual(RGB(hex: 0).mixed(with: RGB(hex: 0xFFFFFF), amount: 2).hex, 0xFFFFFF)
        XCTAssertEqual(RGB(hex: 0).mixed(with: RGB(hex: 0xFFFFFF), amount: 0.5).hex, 0x636363)
    }
    func testAll69PaletteIDsAndLuminanceOrder() {
        XCTAssertEqual(Palette.catalog.map(\.id), Array(1...69))
        for palette in Palette.catalog { XCTAssertEqual(palette.shades.count, 5); XCTAssertEqual(palette.shades.map(\.luminance), palette.shades.map(\.luminance).sorted()) }
    }
    func testSolarizedPairAndForeground() {
        var configuration = ThemePersistence.legacyDefault; configuration.lightPalette = 1; configuration.darkPalette = -1
        XCTAssertEqual(ThemeRules.selection(configuration, dark: true), 2)
        XCTAssertEqual(ThemeRules.colors(configuration, systemDark: false).foreground.hex, 0x586E75)
        XCTAssertEqual(ThemeRules.colors(configuration, systemDark: true).foreground.hex, 0x93A1A1)
    }
    func testNonColorfulDarkAndBackgroundOverrides() {
        var configuration = ThemePersistence.legacyDefault; configuration.colorfulDark = false
        let base = ThemeRules.colors(configuration, systemDark: true)
        XCTAssertEqual(base.background.hex, 0x1B232A); XCTAssertEqual(base.accent.hex, 0xD0E4EE); XCTAssertEqual(base.secondary.hex, 0x86B3C4)
        configuration.defaultBackground = true
        XCTAssertEqual(ThemeRules.colors(configuration, systemDark: true).background.hex, 0x2A2A2A)
        XCTAssertEqual(ThemeRules.colors(configuration, systemDark: false).background.hex, 0xFFFFFF)
    }
    func testDynamicAndUnknownSelection() { var configuration = ThemePersistence.legacyDefault; configuration.lightPalette = 0; XCTAssertEqual(ThemeRules.selection(configuration, dark: false), 0); configuration.lightPalette = 999; XCTAssertEqual(ThemeRules.selection(configuration, dark: false), 0) }
}
final class ComicSeriesTests: XCTestCase {
    private func chapter(_ number: String, series: String = "Series") -> MediaItem { var item = MediaFixture.item("Chapter " + number); var book = MediaFixture.book(); book.comic = ComicMetadata(series: series, number: number, title: number, writer: "Writer"); item.book = book; return item }
    func testNaturalChapterOrderAndAuthor() {
        let result = ComicSeries.grouped([chapter("10"), chapter("2"), chapter("1")])
        XCTAssertEqual(result.first?.chapters.compactMap { $0.book?.comic?.number }, ["1", "2", "10"]); XCTAssertEqual(result.first?.writer, "Writer")
    }
    func testConflictingSeriesFallsBackToOrdinaryFolder() { var a = chapter("1"), b = chapter("2", series: "Other"); a.sourceKind = .files; b.sourceKind = .files; XCTAssertTrue(ComicSeries.grouped([a, b]).isEmpty) }
    func testImportedShelfKeepsIndependentSeries() { XCTAssertEqual(ComicSeries.grouped([chapter("1"), chapter("2", series: "Other")]).count, 2) }
    func testMissingMetadataStillOrdinaryItem() { XCTAssertTrue(ComicSeries.grouped([MediaFixture.item()]).isEmpty) }
    func testResumeLatestChapter() throws {
        let a = chapter("1"), b = chapter("2"), series = try XCTUnwrap(ComicSeries.grouped([a, b]).first)
        XCTAssertEqual(series.resume(history: [])?.id, a.id)
        XCTAssertEqual(series.resume(history: [HistoryEntry(id: b.id, date: Date(), directory: false)])?.id, b.id)
    }
    func testNamespacesAndDirectoriesNeverMerge() {
        var a = chapter("1"), b = chapter("2")
        a.location = ResourceLocation(resource: ResourceID(sourceID: UUID(), objectID: "a/1.cbz"), relativePath: "a/1.cbz")
        b.location = ResourceLocation(resource: ResourceID(sourceID: UUID(), objectID: "a/2.cbz"), relativePath: "a/2.cbz")
        XCTAssertEqual(ComicSeries.grouped([a, b]).count, 2)
    }
}
final class MigrationTests: XCTestCase {
    func testStage1JSONDecodesWithoutNewFields() throws {
        var book = MediaFixture.book(); book.trashed = true; book.progress = ReadingProgress(realPage: 3, characterOffset: 40, pageFraction: 0.4)
        let data = try JSONEncoder().encode([book])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("mediaKind"))
        let migrated = try LegacyLibraryMigration.items(JSONDecoder().decode([Book].self, from: data))
        XCTAssertEqual(migrated[0].id, .imported(book.id)); XCTAssertTrue(migrated[0].trashed); XCTAssertEqual(migrated[0].book?.progress, book.progress)
    }
    func testMigrationRejectsDuplicateUUIDs() { let book = MediaFixture.book(); XCTAssertThrowsError(try LegacyLibraryMigration.items([book, book])) }
    func testBookmarkAvailabilityStates() {
        XCTAssertEqual(BookmarkRules.availability(resolved: true, stale: false, permission: true, exists: true), .available)
        XCTAssertEqual(BookmarkRules.availability(resolved: true, stale: true, permission: true, exists: true), .stale)
        XCTAssertEqual(BookmarkRules.availability(resolved: false, stale: false, permission: true, exists: false), .offline)
        XCTAssertEqual(BookmarkRules.availability(resolved: true, stale: false, permission: false, exists: true), .revoked)
    }
    func testCatalogRoundTripAndDuplicateProtection() throws {
        let source = LocalSource(id: UUID(), name: "Files", bookmark: Data([1, 2]), availability: .offline, libraryRole: true)
        var state = CatalogSnapshot(); state.sources = [source]
        XCTAssertEqual(try JSONDecoder().decode(CatalogSnapshot.self, from: JSONEncoder().encode(state)).validated(), state)
        state.sources.append(source); XCTAssertThrowsError(try state.validated())
    }
    func testCatalogRejectsUnownedAndWritableExternalItems() throws {
        let source = LocalSource(id: UUID(), name: "Files", bookmark: Data(), availability: .available, libraryRole: true)
        var state = CatalogSnapshot(); state.sources = [source]
        var item = MediaFixture.item("page.jpg", source: .files, namespace: source.id); state.externalItems = [item]
        XCTAssertNoThrow(try state.validated()); item.capabilities = .imported; state.externalItems = [item]; XCTAssertThrowsError(try state.validated())
        item.capabilities = .localReadOnly; state.sources = []; state.externalItems = [item]; XCTAssertThrowsError(try state.validated())
    }
    func testStableResourceNamesAndTraversal() throws {
        XCTAssertEqual(try ResourceLocation.normalized("folder/book.cbz"), "folder/book.cbz")
        for value in ["../book", "/book", "C:/book", "a\\book", "a/./book", "a/../book", "a\0b"] { XCTAssertThrowsError(try ResourceLocation.normalized(value)) }
    }
    func testCatalogProgressClampsUntrustedOffsets() throws {
        var state = CatalogSnapshot()
        state.progress = [CatalogProgress(id: .imported(UUID()), progress: MediaProgress(reading: ReadingProgress(realPage: Int.max, characterOffset: Int.max, pageFraction: 4, chapterOffset: -3), pageCount: 3))]
        let progress = try state.validated().progress[0].progress
        XCTAssertEqual(progress.reading.realPage, 2); XCTAssertEqual(progress.reading.pageFraction, 1); XCTAssertEqual(progress.reading.chapterOffset, 0)
    }
    func testLegacyHistoryDisabledPreservesLastRead() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
        var book = MediaFixture.book(); book.lastRead = Date(timeIntervalSince1970: 10)
        let next = try LibraryJournal.saveProgress(id: book.id, progress: ReadingProgress(realPage: 3), pageCount: 10, charset: .automatic, books: [book], root: root, recordHistory: false)
        XCTAssertEqual(next[0].lastRead, book.lastRead); XCTAssertEqual(next[0].progress.realPage, 3)
    }
}
final class SlideshowTests: XCTestCase {
    func testSequentialStopsAtEnd() { var machine = SlideshowMachine(); machine.start(count: 4, page: 2, shuffled: false); XCTAssertEqual(machine.advance(loop: false), 3); XCTAssertNil(machine.advance(loop: false)); XCTAssertFalse(machine.active) }
    func testShuffleVisitsEveryPageExactlyOnce() { var machine = SlideshowMachine(); machine.start(count: 20, page: 8, shuffled: true); var pages = [machine.page]; while let page = machine.advance(loop: false) { pages.append(page) }; XCTAssertEqual(pages.first, 8); XCTAssertEqual(Set(pages).count, 20) }
    func testLoopAndCancellation() { var machine = SlideshowMachine(); machine.start(count: 2, page: 0, shuffled: false); XCTAssertEqual(machine.advance(loop: true), 1); XCTAssertEqual(machine.advance(loop: true), 0); machine.stop(); XCTAssertNil(machine.advance(loop: true)) }
    func testEmptyAndSinglePageDoNotStart() { for count in [0, 1] { var machine = SlideshowMachine(); machine.start(count: count, page: 0, shuffled: true); XCTAssertFalse(machine.active) } }
}
