import Foundation
import XCTest
@testable import ReaderCore

final class GalleryRulesTests: XCTestCase {
    private let source = UUID(uuidString: "33FBA641-90C9-4C22-9F0B-0F16F6087312")!
    private func entry(_ name: String, id: String? = nil, size: Int64 = 1, date: Double = 0, kind: MediaKind = .image) -> RemoteEntry {
        RemoteEntry(id: id ?? name, title: (name as NSString).lastPathComponent, path: name, kind: kind, size: size, modified: Date(timeIntervalSince1970: date))
    }
    private func pages(_ entries: [RemoteEntry], directory: String = "") -> [GalleryPage] { GalleryRules.remote(entries, directory: directory, kind: .webDAV) }
    private func plan(_ entries: [RemoteEntry], order: GalleryOrder = .sorted(.name, descending: false), selected: String? = nil, saved: ReadingProgress? = nil) throws -> GalleryPlan {
        try GalleryRules.plan(pages(entries), order: order, selectedID: selected, saved: saved, anchor: { "img-v1-" + $0 })
    }
    func testEmptyGalleryRejects() { XCTAssertThrowsError(try plan([])) }
    func testSingleImageOpens() throws { XCTAssertEqual(try plan([entry("one.JPG")]).pages.count, 1) }
    func testEightImagesSelectedFifthByExactID() throws {
        let entries = (1...8).reversed().map { entry(String(format: "%03d.jpg", $0)) }
        let value = try plan(entries, selected: "005.jpg")
        XCTAssertEqual(value.startIndex, 4); XCTAssertEqual(value.pages.count, 8)
        XCTAssertEqual(value.pages[value.startIndex - 1].id, "004.jpg"); XCTAssertEqual(value.pages[value.startIndex + 1].id, "006.jpg")
    }
    func testExplicitSelectionOverridesSavedAnchorAndFraction() throws {
        let value = try plan([entry("1.jpg"), entry("2.jpg")], selected: "2.jpg", saved: ReadingProgress(realPage: 0, pageFraction: 0.8, chapterID: "img-v1-1.jpg"))
        XCTAssertEqual(value.startIndex, 1); XCTAssertEqual(value.fraction, 0)
    }
    func testNaturalNumericNamesAndUppercaseExtensions() throws {
        let entries = [entry("10.jpg"), entry("02.PNG"), entry("1.JPG")]
        XCTAssertEqual(try plan(entries).pages.map(\.name), ["1.JPG", "02.PNG", "10.jpg"])
        XCTAssertEqual(GalleryRules.catalog(entries, kind: .webDAV, preferences: FolderPreferences()).map(\.title), ["1.JPG", "02.PNG", "10.jpg"])
        var named = entry("005.jpg"); named.title = "Different display label"
        XCTAssertEqual(pages([named]).first?.name, "005.jpg"); XCTAssertEqual(named.imageFilename, "005.jpg")
    }
    func testSameNameDifferentIDsStableTie() throws {
        XCTAssertEqual(try plan([entry("same.jpg", id: "b"), entry("same.jpg", id: "a")]).pages.map(\.id), ["a", "b"])
    }
    func testDuplicateIDUsesFirstValidRecord() throws {
        var unreadable = entry("bad.jpg", id: "x"); unreadable.capabilities = []
        let value = pages([unreadable, entry("good.jpg", id: "x"), entry("later.jpg", id: "x")])
        XCTAssertEqual(value.count, 1); XCTAssertEqual(value.first?.name, "good.jpg"); XCTAssertEqual(value.first?.originalIndex, 1)
    }
    func testMixedMediaAndSubdirectoriesExcluded() {
        XCTAssertEqual(pages([entry("a.jpg"), entry("x.zip", kind: .archive), entry("z.mp4", kind: .video), entry("sub/b.jpg"), entry("folder", kind: .directory)]).map(\.id), ["a.jpg"])
    }
    func testHiddenPathComponentsExcluded() { XCTAssertTrue(pages([entry(".hidden.jpg"), entry(".trash/a.jpg")]).isEmpty) }
    func testDateSortAndNameTieBreak() throws {
        XCTAssertEqual(try plan([entry("10.jpg", date: 1), entry("2.jpg", date: 1), entry("1.jpg", date: 2)], order: .sorted(.date, descending: false)).pages.map(\.id), ["2.jpg", "10.jpg", "1.jpg"])
    }
    func testSizeSortAndDescendingTies() throws {
        XCTAssertEqual(try plan([entry("2.jpg", size: 2), entry("10.jpg", size: 2), entry("1.jpg", size: 1)], order: .sorted(.size, descending: true)).pages.map(\.id), ["10.jpg", "2.jpg", "1.jpg"])
    }
    func testServerOrderCanBeExitedByExplicitNameSort() throws {
        let first = try plan([entry("10.jpg"), entry("1.jpg"), entry("2.jpg")], order: .server)
        XCTAssertEqual(first.pages.map(\.id), ["10.jpg", "1.jpg", "2.jpg"])
        let sorted = try GalleryRules.plan(first.pages, order: .sorted(.name, descending: false), selectedID: "10.jpg")
        XCTAssertEqual(sorted.startIndex, 2)
    }
    func testMissingClickedPageRequiresRefresh() { XCTAssertThrowsError(try plan([entry("1.jpg")], selected: "missing")) }
    func testSavedAnchorSurvivesOrderChanges() throws {
        let value = try plan([entry("1.jpg"), entry("2.jpg"), entry("3.jpg")], order: .sorted(.name, descending: true), saved: ReadingProgress(realPage: 0, pageFraction: 0.4, chapterID: "img-v1-2.jpg"))
        XCTAssertEqual(value.startIndex, 1); XCTAssertEqual(value.fraction, 0.4)
    }
    func testDeletedAnchorClampsLegacyIndex() throws {
        XCTAssertEqual(try plan([entry("1.jpg"), entry("2.jpg")], saved: ReadingProgress(realPage: 7, chapterID: "img-v1-deleted")).startIndex, 1)
    }
    func testForeignChapterIDIsNotGalleryAnchor() throws {
        XCTAssertEqual(try plan([entry("1.jpg"), entry("2.jpg")], saved: ReadingProgress(realPage: 1, chapterID: "1.jpg")).startIndex, 1)
    }
    func testSearchCompletenessChangesOneResultToEightPages() throws {
        let complete = (1...8).map { entry("d/\($0).jpg") }
        let value = try GalleryRules.plan(pages(complete, directory: "d"), order: .sorted(.name, descending: false), selectedID: "d/5.jpg")
        XCTAssertEqual(value.pages.count, 8); XCTAssertEqual(value.startIndex, 4)
    }
    private func file(_ path: String, source: UUID? = nil, hidden: Bool = false, trashed: Bool = false, member: String? = nil) -> MediaItem {
        MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: source ?? self.source, objectID: path), relativePath: path, archiveMember: member), title: (path as NSString).lastPathComponent, kind: .image, sourceKind: .files, size: 1, modified: .distantPast, capabilities: .localReadOnly, hidden: hidden, trashed: trashed)
    }
    func testFilesRootOnlyDirectVisibleUntrashedNonArchivePages() {
        let values = [file("1.jpg"), file("sub/2.jpg"), file("3.jpg", hidden: true), file("4.jpg", trashed: true), file("5.jpg", member: "5.jpg"), file("6.jpg", source: UUID())]
        XCTAssertEqual(GalleryRules.files(values, source: source, directory: "", preferences: FolderPreferences(), favorites: []).map(\.id), ["1.jpg"])
    }
    func testFilesSubdirectoryUsesFavoritesFirstAndExactSource() {
        let a = file("d/1.jpg"), b = file("d/2.jpg")
        XCTAssertEqual(GalleryRules.files([a,b,file("d/sub/3.jpg"),file("d/1.jpg", source: UUID())], source: source, directory: "d", preferences: FolderPreferences(), favorites: [b.id]).map(\.id), [b.id.objectID,a.id.objectID])
    }
    func testPaginationAllowsImagesOnlyOnLaterPage() throws {
        var pagination = GalleryPagination(); try pagination.append(count: 0, next: "page2"); try pagination.append(count: 8, next: nil)
        XCTAssertEqual(pagination.count, 8); XCTAssertEqual(pagination.batches, 2)
    }
    func testRepeatedNextRejected() throws {
        var p = GalleryPagination(); try p.append(count: 1, next: "same"); XCTAssertThrowsError(try p.append(count: 1, next: "same"))
    }
    func testEmptyNonterminalBatchRejected() throws {
        var p = GalleryPagination(); try p.append(count: 1, next: "a"); XCTAssertThrowsError(try p.append(count: 0, next: "b"))
    }
    func testPaginationExactCountAndBatchLimits() throws {
        var p = GalleryPagination(); try p.append(count: GalleryBudget.listingCount, next: nil); XCTAssertThrowsError(try p.append(count: 1, next: nil))
        var q = GalleryPagination(); for i in 0..<200 { try q.append(count: 1, next: String(i)) }; XCTAssertThrowsError(try q.append(count: 1, next: nil))
    }
    func testOrientedAspectAndWideCover() {
        XCTAssertEqual(GalleryRules.aspect(width: 400, height: 800, orientation: 1), 0.5)
        for orientation in 5...8 { XCTAssertEqual(GalleryRules.aspect(width: 400, height: 800, orientation: orientation), 2) }
        XCTAssertNil(GalleryRules.aspect(width: .infinity, height: 1, orientation: 1)); XCTAssertNil(GalleryRules.aspect(width: 0, height: 1, orientation: 1))
    }
    func testOddEvenSpreadsAndRTLSecondPageFocus() {
        for count in [7,8] {
            let spread = SpreadLayout(pageCount: count, dual: true, cover: false, rtl: true)
            XCTAssertEqual(GalleryRules.focus(pages: spread.pages(in: spread.slot(for: 1)).compactMap { $0 }, current: 1), 1)
            XCTAssertEqual(spread.pages(in: spread.count - 1).compactMap { $0 }.max(), count - 1)
        }
    }
    func testExactByteLimitUnknownLengthAndShortRead() throws {
        try GalleryBudget.validate(count: GalleryBudget.pageBytes, expected: Int64(GalleryBudget.pageBytes), limit: GalleryBudget.pageBytes)
        try GalleryBudget.validate(count: 10, expected: nil, limit: 10)
        XCTAssertThrowsError(try GalleryBudget.validate(count: 11, expected: nil, limit: 10))
        XCTAssertThrowsError(try GalleryBudget.validate(count: 9, expected: 10, limit: 10))
        XCTAssertThrowsError(try GalleryBudget.validate(count: 0, expected: nil, limit: 10))
    }
    func testCacheReservationsLRUAndPinnedReaders() throws {
        var cache = GalleryCacheRules(byteLimit: 10, countLimit: 2)
        let first = UUID(); _ = try cache.reserve(5, id: first); _ = try cache.publish(key: "a", bytes: 5, reservation: first)
        let second = UUID(); _ = try cache.reserve(5, id: second); _ = try cache.publish(key: "b", bytes: 5, reservation: second)
        cache.pin("a")
        let third = UUID(); XCTAssertEqual(try cache.reserve(5, id: third), ["b"])
        _ = try cache.publish(key: "c", bytes: 5, reservation: third); XCTAssertEqual(cache.used, 10)
        XCTAssertNotNil(cache.entries["a"]); cache.unpin("a"); cache.touch("c")
        let last = UUID(); XCTAssertEqual(try cache.reserve(5, id: last), ["a"]); cache.release(last); XCTAssertEqual(cache.reserved, 0)
    }
    func testCacheCannotEvictPinnedFileOrOverReserve() throws {
        var cache = GalleryCacheRules(byteLimit: 10, countLimit: 1)
        let id = UUID(); _ = try cache.reserve(10, id: id); XCTAssertThrowsError(try cache.reserve(1, id: UUID()))
        _ = try cache.publish(key: "a", bytes: 10, reservation: id); cache.pin("a")
        XCTAssertThrowsError(try cache.reserve(1, id: UUID())); XCTAssertNotNil(cache.entries["a"])
    }
    func testPlexPhotoRequiresRealPartInJSONAndXML() throws {
        let json = Data(#"{"MediaContainer":{"Metadata":[{"key":"/library/metadata/1","type":"photo","ratingKey":"1","thumb":"/thumb/1","Media":[{"Part":[{"key":"/library/parts/1/image.jpg","size":42}]}]},{"key":"/library/metadata/2","type":"photo","thumb":"/thumb/2"}]}}"#.utf8)
        let values = try ServerCatalogParser.plex(json).entries
        XCTAssertEqual(values[0].kind, .image); XCTAssertEqual(values[0].path, "/library/parts/1/image.jpg")
        XCTAssertEqual(values[1].kind, .file); XCTAssertFalse(values[1].capabilities.contains(.read))
        let xml = Data(#"<MediaContainer><Photo key="/library/metadata/1" ratingKey="1"><Media><Part key="/library/parts/1/image.jpg"/></Media></Photo><Photo key="/library/metadata/2" thumb="/thumb/2"/></MediaContainer>"#.utf8)
        let photos = try ServerCatalogParser.plex(xml).entries
        XCTAssertEqual(photos[0].kind, .image); XCTAssertEqual(photos[0].path, values[0].path)
        XCTAssertEqual(photos[1].kind, .file)
    }
    func testFinPhotoWithoutImplementedOriginalEndpointIsNotVideo() throws {
        let values = try ServerCatalogParser.fin(Data(#"{"Items":[{"Id":"1","Name":"Photo","Type":"Photo"}]}"#.utf8))
        XCTAssertEqual(values.first?.kind, .file); XCTAssertEqual(values.first?.capabilities, [])
    }
    func testUnknownLengthReservesFullBudgetAndPublishReleasesUnusedBytes() throws {
        var cache = GalleryCacheRules(byteLimit: GalleryBudget.originalDiskBytes, countLimit: GalleryBudget.originalCount)
        let id = UUID(); _ = try cache.reserve(GalleryBudget.pageBytes, id: id)
        XCTAssertEqual(cache.reserved, GalleryBudget.pageBytes)
        _ = try cache.publish(key: "small", bytes: 1024, reservation: id)
        XCTAssertEqual(cache.used, 1024); XCTAssertEqual(cache.reserved, 0)
        let over = UUID(); _ = try cache.reserve(1024, id: over)
        XCTAssertThrowsError(try cache.publish(key: "too-large", bytes: 1025, reservation: over)); cache.release(over)
    }
}
