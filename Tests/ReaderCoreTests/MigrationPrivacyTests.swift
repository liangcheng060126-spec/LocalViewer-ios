import XCTest
@testable import ReaderCore

// Exact synthesized Codable shape from Stage 1 commit a9a257de20. Only the
// content and UUIDs are synthetic; no newer optional model fields are present.
enum Stage1Sample {
    static let library = Data(#"[{"id":"ABABABAB-1111-2222-3333-444444444444","title":"Stage 1 TXT","kind":"text","sourceName":"stage1.txt","fingerprint":"stage1-fingerprint","pageCount":20,"imported":1000,"lastRead":2000,"trashed":false,"progress":{"realPage":5,"chapterIndex":2,"characterOffset":120,"pageFraction":0.25},"charset":1},{"id":"CDCDCDCD-1111-2222-3333-444444444444","title":"Stage 1 recycle bin","kind":"image","sourceName":"stage1.cbz","fingerprint":"stage1-comic-fingerprint","pageCount":8,"imported":1001,"lastRead":2001,"trashed":true,"progress":{"realPage":3,"pageFraction":0.5},"charset":0,"comic":{"series":"Stage 1 series","number":"2","title":"Synthetic comic","writer":"Synthetic author"}}]"#.utf8)
    static let progress = Data(#"{"ABABABAB-1111-2222-3333-444444444444":{"realPage":6,"chapterIndex":2,"characterOffset":150,"pageFraction":0.75},"CDCDCDCD-1111-2222-3333-444444444444":{"realPage":3,"pageFraction":0.5}}"#.utf8)
    static func install(_ root: URL) throws {
        try library.write(to: root.appendingPathComponent("library.json")); try progress.write(to: root.appendingPathComponent("progress.json"))
    }
}
final class Stage1MigrationTests: XCTestCase {
    func testActualStage1EncoderResourcesMatchLegacyModelShape() throws {
        let libraryURL = try XCTUnwrap(Bundle.module.url(forResource: "stage1-library", withExtension: "json", subdirectory: "Fixtures"))
        let progressURL = try XCTUnwrap(Bundle.module.url(forResource: "stage1-progress", withExtension: "json", subdirectory: "Fixtures"))
        let library = try Data(contentsOf: libraryURL), progress = try Data(contentsOf: progressURL)
        XCTAssertEqual(try JSONDecoder().decode([Book].self, from: library), try JSONDecoder().decode([Book].self, from: Stage1Sample.library))
        XCTAssertEqual(try JSONDecoder().decode([String: ReadingProgress].self, from: progress), try JSONDecoder().decode([String: ReadingProgress].self, from: Stage1Sample.progress))
        for key in ["mediaKind", "byteCount", "modified", "chapterID", "chapterOffset"] { XCTAssertFalse(String(decoding: library, as: UTF8.self).contains("\"" + key + "\"")) }
        try BackupTestFixtures.root { root in
            try library.write(to: root.appendingPathComponent("library.json")); try progress.write(to: root.appendingPathComponent("progress.json"))
            let books = try MigrationRules.books(root: root)
            XCTAssertEqual(books[0].progress.realPage, 6); XCTAssertTrue(books[1].trashed)
            XCTAssertEqual(try MigrationRules.run(root: root, catalog: CatalogSnapshot(), books: books).history.count, 1)
        }
    }
    func testStage1ExactJSONPreservesAllFieldsAndDetachedProgress() throws {
        try BackupTestFixtures.root { root in
            try Stage1Sample.install(root)
            let books = try MigrationRules.books(root: root)
            XCTAssertEqual(books.count, 2); XCTAssertEqual(books[0].id.uuidString, "ABABABAB-1111-2222-3333-444444444444")
            XCTAssertEqual(books[0].sourceName, "stage1.txt"); XCTAssertEqual(books[0].fingerprint, "stage1-fingerprint")
            XCTAssertEqual(books[0].progress.realPage, 6); XCTAssertEqual(books[0].progress.chapterIndex, 2); XCTAssertEqual(books[0].progress.characterOffset, 150)
            XCTAssertEqual(books[0].progress.pageFraction, 0.75); XCTAssertEqual(books[0].charset, .utf8)
            XCTAssertTrue(books[1].trashed); XCTAssertEqual(books[1].comic?.series, "Stage 1 series"); XCTAssertEqual(books[1].progress.realPage, 3)
            let catalog = try MigrationRules.run(root: root, catalog: CatalogSnapshot(), books: books)
            XCTAssertEqual(catalog.progress.count, 2); XCTAssertEqual(catalog.history.count, 1)
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("library.json")), Stage1Sample.library)
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("stage1-original-progress.json")), Stage1Sample.progress)
        }
    }
    func testStage1ToM4IdempotentAfterHistoryDeletion() throws {
        try BackupTestFixtures.root { root in
            try Stage1Sample.install(root); let books = try MigrationRules.books(root: root)
            var catalog = try MigrationRules.run(root: root, catalog: CatalogSnapshot(), books: books)
            catalog.history = []
            XCTAssertEqual(try MigrationRules.run(root: root, catalog: catalog, books: books), catalog)
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("stage1-original-library.json")), Stage1Sample.library)
        }
    }
    func testM1HistoryMarkerDoesNotResurrectHistoryButMigratesProgress() throws {
        try BackupTestFixtures.root { root in
            try Stage1Sample.install(root); try Data("1".utf8).write(to: root.appendingPathComponent("media-migration-v1.done"))
            let catalog = try MigrationRules.run(root: root, catalog: CatalogSnapshot(), books: MigrationRules.books(root: root))
            XCTAssertTrue(catalog.history.isEmpty); XCTAssertEqual(catalog.progress.count, 2)
        }
    }
    func testCorruptProgressRetainsOriginalFilesAndNoMarker() throws {
        try BackupTestFixtures.root { root in
            try Stage1Sample.install(root); let corrupt = Data("{invalid".utf8)
            try corrupt.write(to: root.appendingPathComponent("progress.json"))
            XCTAssertThrowsError(try MigrationRules.books(root: root))
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("library.json")), Stage1Sample.library)
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("progress.json")), corrupt)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(MigrationRules.marker).path))
        }
    }
    func testInvalidLegacyUUIDAndPathDoNotProduceNewIndex() throws {
        try BackupTestFixtures.root { root in
            let corrupt = Data(String(decoding: Stage1Sample.library, as: UTF8.self).replacingOccurrences(of: "stage1.txt", with: "../escape.txt").utf8)
            try corrupt.write(to: root.appendingPathComponent("library.json"))
            XCTAssertThrowsError(try MigrationRules.books(root: root)); XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("library.json")), corrupt)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("media-index-v1.json").path))
        }
    }
    func testDisabledHistoryMigrationStillPreservesPositions() throws {
        let books = try JSONDecoder().decode([Book].self, from: Stage1Sample.library)
        var catalog = CatalogSnapshot(); catalog.historyPolicy.enabled = false
        let migrated = try MigrationRules.catalog(catalog, books: books, includeHistory: true)
        XCTAssertTrue(migrated.history.isEmpty); XCTAssertEqual(migrated.progress.count, 2)
    }
    func testLegacyPreferencesIndependentModesAndSharedSpeedAreIdempotent() throws {
        let name = "LocalViewer.MigrationTest." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "pref_double_tap_to_zoom"); defaults.set(1, forKey: "image_auto_turn_mode"); defaults.set(2, forKey: "ebook_auto_turn_mode")
        defaults.set(-7000, forKey: "reader_auto_turn_position"); defaults.set(4, forKey: "pref_default_reading_mode_key")
        MigrationRules.preferences(defaults); let captured = try BackupPreferences.capture(defaults)
        MigrationRules.preferences(defaults); XCTAssertEqual(try BackupPreferences.capture(defaults), captured)
        XCTAssertEqual(captured["reader_double_tap_action"], .integer(1)); XCTAssertEqual(captured["image_auto_turn_mode"], .integer(1)); XCTAssertEqual(captured["ebook_auto_turn_mode"], .integer(2))
        XCTAssertEqual(captured["reader_auto_turn_position"], .integer(-7000))
        defaults.set(0, forKey: "reader_double_tap_action"); MigrationRules.preferences(defaults); XCTAssertEqual(defaults.integer(forKey: "reader_double_tap_action"), 0)
    }
    func testOldCatalogWithoutNewPrivacyFieldsDecodes() throws {
        let old = #"{"schema":1,"sources":[],"externalItems":[],"favorites":[],"history":[],"progress":[],"searches":[],"folders":{},"historyPolicy":{"enabled":false,"recordDirectories":true,"recordSearches":true,"enabledMask":510,"defaultMask":504,"defaultCategory":0}}"#
        let catalog = try JSONDecoder().decode(CatalogSnapshot.self, from: Data(old.utf8))
        XCTAssertFalse(catalog.historyPolicy.enabled); XCTAssertEqual(catalog.privacyPolicy.backgroundCover, .opaque)
    }
}
final class GlobalPrivacyTests: XCTestCase {
    private func item(_ kind: MediaKind, source: SourceKind) -> MediaItem {
        MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: UUID(), objectID: "synthetic"), relativePath: "synthetic"), title: "Synthetic", kind: kind, sourceKind: source, size: 0, modified: .distantPast, capabilities: .localReadOnly)
    }
    func testMasterHistorySwitchDeniesEveryMediaAndEverySource() {
        var policy = HistoryPolicy(); policy.enabled = false
        let gate = HistoryAuthorization(); gate.set(policy)
        for source in SourceKind.allCases {
            for kind in MediaKind.allCases {
                let value = item(kind, source: source)
                XCTAssertFalse(policy.permits(value)); XCTAssertFalse(gate.permits(value))
                if [.audio, .video, .playlist].contains(kind) { XCTAssertFalse(PlaybackPrivacy.permits(value, policy: policy)) }
            }
        }
        XCTAssertFalse(gate.permitsSearch())
    }
    func testMediaSwitchAlsoAppliesToPlexMusic() {
        var policy = HistoryPolicy(); policy.enabledMask &= ~(1 << HistoryCategory.music.rawValue)
        for source in [SourceKind.plex, .emby, .jellyfin, .navidrome] {
            XCTAssertFalse(policy.permits(item(.audio, source: source)))
            XCTAssertFalse(PlaybackPrivacy.permits(item(.audio, source: source), policy: policy))
        }
    }
    func testSourceSwitchAppliesAcrossAllItsContentKinds() {
        var policy = HistoryPolicy(); policy.excludedSources = [.plex, .opds, .webDAV]
        for source in policy.excludedSources! { for kind in MediaKind.allCases { XCTAssertFalse(policy.permits(item(kind, source: source))) } }
        XCTAssertTrue(policy.permits(item(.audio, source: .imported)))
    }
    func testDirectorySearchAndHiddenControls() {
        var policy = HistoryPolicy(); policy.recordDirectories = false; policy.recordSearches = false
        XCTAssertFalse(policy.permits(item(.directory, source: .files)))
        var hidden = item(.image, source: .files); hidden.hidden = true
        XCTAssertFalse(policy.permits(hidden)); policy.recordHidden = true; XCTAssertTrue(policy.permits(hidden))
        let gate = HistoryAuthorization(); gate.set(policy); XCTAssertFalse(gate.permitsSearch())
    }
    func testRuntimeToggleDeniesAlreadyQueuedHistoryPermission() {
        let gate = HistoryAuthorization(), value = item(.epub, source: .files)
        XCTAssertTrue(gate.permits(value)); var policy = HistoryPolicy(); policy.enabled = false; gate.set(policy)
        XCTAssertFalse(gate.permits(value)); policy.enabled = true; gate.set(policy); XCTAssertTrue(gate.permits(value))
    }
    func testPrivacyRoundTripAndInvalidDelayRejected() throws {
        var value = BackupTestFixtures.payload(); var privacy = PrivacyPolicy()
        privacy.backgroundCover = .blur; privacy.appLock = true; privacy.unlockDelaySeconds = 60; privacy.coverCache = false; privacy.serverArtwork = false
        value.catalog.privacy = privacy
        XCTAssertEqual(try BackupArchive.decode(BackupArchive.encode(value)).catalog.privacy, privacy)
        value.catalog.privacy?.unlockDelaySeconds = -1
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(value)))
    }
    func testPreferenceWhitelistExcludesNetworkAndBackupSecrets() throws {
        let name = "LocalViewer.PrivacyTest." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
        for key in ["password", "token", "backup_password", "server_url", "path"] { defaults.set("PRIVATE-SENTINEL", forKey: key) }
        defaults.set(true, forKey: "music_resume")
        let values = try BackupPreferences.capture(defaults)
        XCTAssertEqual(values, ["music_resume": .boolean(true)])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(values), as: UTF8.self).contains("PRIVATE-SENTINEL"))
    }
    func testCurrentPreferencesRestoreRejectsUnknownAndWrongTypes() throws {
        XCTAssertThrowsError(try BackupPreferences.validate(["video_volume": .integer(-1)]))
        XCTAssertThrowsError(try BackupPreferences.validate(["music_engine": .string("unknown")]))
        XCTAssertThrowsError(try BackupPreferences.validate(["reader_fast_tap": .integer(1)]))
        XCTAssertThrowsError(try BackupPreferences.validate(["reader_sort_not-a-uuid": .integer(0)]))
    }
    func testAutomaticQueuePersistenceFollowsMasterMediaAndSourceSwitches() throws {
        var book = BackupTestFixtures.book(); book.sourceName = "synthetic.flac"; book.mediaKind = .audio
        var item = try XCTUnwrap(LegacyLibraryMigration.items([book]).first), queue = MusicQueue()
        queue.replace([.whole(item)], start: nil)
        let gate = HistoryAuthorization(); XCTAssertTrue(gate.permitsQueue(queue))
        var policy = HistoryPolicy(); policy.enabled = false; gate.set(policy)
        XCTAssertFalse(gate.permitsQueue(queue)); XCTAssertFalse(gate.permitsQueue(MusicQueue()))
        policy.enabled = true; policy.enabledMask &= ~(1 << HistoryCategory.music.rawValue); gate.set(policy)
        XCTAssertFalse(gate.permitsQueue(queue))
        policy = HistoryPolicy(); policy.excludedSources = [.plex]; gate.set(policy)
        item.sourceKind = .plex; queue.replace([.whole(item)], start: nil)
        XCTAssertFalse(gate.permitsQueue(queue))
    }
}
final class MilestoneDiagnosticTests: XCTestCase {
    func testEveryAddedOfflineProbeRunsRealParserOrCrypto() throws {
        for probe in [Probe.epubParser, .comicInfo, .themeFolders, .webDAVParser, .mediaCatalog, .rangeRules, .cueParser, .subtitleParser, .backupCrypto, .migration] {
            XCTAssertTrue(try MilestoneProbes.check(probe), probe.rawValue)
        }
    }
    func testDeviceAcceptanceNeverInheritedFromOfflineProbe() throws {
        let report = DiagnosticReport(channel: .local, device: .iphone, systemMajor: 16, systemMinor: 0, physical: false, statuses: [.backupCrypto: .pass])
        for probe in MilestoneProbes.deviceOnly { XCTAssertEqual(report.probes[probe.rawValue], .untested) }
        XCTAssertEqual(report.build, 10)
    }
    func testExpandedReportContainsOnlyFixedWhitelistEnums() throws {
        let statuses = Dictionary(uniqueKeysWithValues: Probe.allCases.map { ($0, ProbeStatus.pass) })
        let report = DiagnosticReport(channel: .codemagic, device: .ipad, systemMajor: 16, systemMinor: 4, physical: true, statuses: statuses)
        let json = try report.json(), object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), Set(DiagnosticReport.CodingKeys.allCases.map(\.rawValue)))
        let probes = try XCTUnwrap(object["probes"] as? [String: String]); XCTAssertEqual(Set(probes.keys), Set(Probe.allCases.map(\.rawValue)))
        for value in probes.values { XCTAssertNotNil(ProbeStatus(rawValue: value)) }
        for secret in [".lvbackup", "synthetic.txt", "/private", "https://", "192.168.", "PASSWORD-SENTINEL", "ACCOUNT-SENTINEL", "TOKEN-SENTINEL", "UDID", "stack", "password"] { XCTAssertFalse(json.contains(secret)) }
    }
}
