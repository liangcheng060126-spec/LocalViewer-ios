import XCTest
@testable import ReaderCore

final class FinalLockRegressionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1000)
    private func policy(_ delay: Int) -> PrivacyPolicy { var value = PrivacyPolicy(); value.appLock = true; value.unlockDelaySeconds = delay; return value }
    func testColdLaunchIsLockedForEveryDelay() {
        for delay in [0, 60, 300] {
            var lock = PrivacyLockMachine(enabled: true)
            XCTAssertEqual(lock.state, .locked)
            lock.active(policy: policy(delay), now: now); XCTAssertEqual(lock.state, .locked)
        }
    }
    func testExpiredLockStaysLockedThroughRepeatedActivation() throws {
        for delay in [0, 60, 300] {
            var lock = PrivacyLockMachine(enabled: true)
            lock.active(policy: policy(delay), now: now)
            lock.complete(try XCTUnwrap(lock.begin()), success: true)
            lock.inactive(now: now); lock.background()
            lock.active(policy: policy(delay), now: now.addingTimeInterval(Double(delay + 1)))
            XCTAssertEqual(lock.state, .locked)
            for _ in 0..<3 { lock.inactive(now: now); lock.active(policy: policy(delay), now: now); XCTAssertEqual(lock.state, .locked) }
        }
    }
    func testUnexpiredDelayPreservesValidUnlock() throws {
        for delay in [60, 300] {
            var lock = PrivacyLockMachine(enabled: true); lock.active(policy: policy(delay), now: now)
            lock.complete(try XCTUnwrap(lock.begin()), success: true)
            lock.inactive(now: now); lock.background()
            lock.active(policy: policy(delay), now: now.addingTimeInterval(Double(delay - 1)))
            XCTAssertEqual(lock.state, .unlocked)
        }
    }
    func testCancellationAndFailureNeverUnlock() throws {
        var lock = PrivacyLockMachine(enabled: true); lock.active(policy: policy(60), now: now)
        for _ in 0..<3 { lock.complete(try XCTUnwrap(lock.begin()), success: false); XCTAssertEqual(lock.state, .locked) }
    }
    func testStaleCallbackAfterBackgroundCannotUnlockNewRequest() throws {
        var lock = PrivacyLockMachine(enabled: true); lock.active(policy: policy(300), now: now)
        let stale = try XCTUnwrap(lock.begin()); lock.inactive(now: now); lock.background()
        lock.active(policy: policy(300), now: now); let current = try XCTUnwrap(lock.begin())
        lock.complete(stale, success: true); XCTAssertEqual(lock.state, .authenticating)
        lock.complete(current, success: true); XCTAssertEqual(lock.state, .unlocked)
    }
    func testSystemAuthenticationInactiveSuccessWaitsForForeground() throws {
        var lock = PrivacyLockMachine(enabled: true); lock.active(policy: policy(0), now: now)
        let token = try XCTUnwrap(lock.begin()); lock.inactive(now: now)
        lock.complete(token, success: true); XCTAssertEqual(lock.state, .authenticating)
        lock.active(policy: policy(0), now: now); XCTAssertEqual(lock.state, .unlocked)
    }
    func testSystemInterruptionInvalidatesPendingAuthentication() throws {
        var lock = PrivacyLockMachine(enabled: true); lock.active(policy: policy(0), now: now)
        let token = try XCTUnwrap(lock.begin()); lock.inactive(now: now); lock.complete(token, success: true)
        lock.background(); lock.active(policy: policy(0), now: now)
        XCTAssertEqual(lock.state, .locked)
    }
    func testEnablingLockInForegroundImmediatelyRequiresAuthentication() {
        var lock = PrivacyLockMachine(enabled: false); lock.active(policy: PrivacyPolicy(), now: now)
        XCTAssertEqual(lock.state, .unlocked)
        lock.active(policy: policy(300), now: now); XCTAssertEqual(lock.state, .locked)
    }
}

final class FinalBackupBusinessTests: XCTestCase {
    private func roundTrip(_ value: BackupPayload) throws {
        for includeHistory in [false, true] {
            var selection = value.selection; selection.history = includeHistory
            let selected = value.selected(selection)
            let decoded = try BackupArchive.decode(BackupArchive.encode(selected))
            XCTAssertEqual(decoded, selected)
            for mode in RestoreMode.allCases {
                let restored = try RestorePlan.make(current: selected, incoming: decoded, mode: mode)
                XCTAssertEqual(restored.catalog.folders, selected.catalog.folders)
                XCTAssertEqual(restored.readerModeProgress, selected.readerModeProgress)
            }
        }
    }
    private func folder(_ key: String) throws {
        var value = BackupTestFixtures.payload(); var preferences = FolderPreferences()
        preferences.field = .date; preferences.grid = false; preferences.ratio = .natural; preferences.descending["date"] = true
        value.catalog.folders[key] = preferences; try roundTrip(value)
    }
    func testLibraryUISortGridAndRatioRoundTrip() throws { try folder("library:false:true:1:false") }
    func testHistoryUISortGridAndRatioRoundTrip() throws { try folder("history:8") }
    func testSeriesUISortGridAndRatioRoundTrip() throws { try folder("series:Series / Unicode 中文:Book") }
    func testTrashUISortGridAndRatioRoundTrip() throws { try folder("trash") }
    func testImportedLibraryRootHistoryMergeAndReplace() throws {
        var value = BackupTestFixtures.payload()
        let root = HistoryEntry(id: ResourceID(sourceID: ResourceID.importedSource, objectID: ""), date: Date(), directory: true)
        value.catalog.history.append(root)
        let decoded = try BackupArchive.decode(BackupArchive.encode(value))
        for mode in RestoreMode.allCases {
            let result = try RestorePlan.make(current: value, incoming: decoded, mode: mode)
            XCTAssertTrue(result.catalog.history.contains(root))
        }
    }
    private func archive(_ suffix: String) throws {
        var value = BackupTestFixtures.payload(); value.books[0].sourceName = "comic." + suffix
        let member = ResourceID(sourceID: ResourceID.importedSource, objectID: value.books[0].id.uuidString + "#folder/中文 #1.txt")
        value.catalog.progress.append(CatalogProgress(id: member, progress: MediaProgress(reading: ReadingProgress(realPage: 2, characterOffset: 320), pageCount: 8)))
        try roundTrip(value)
        let decoded = try BackupArchive.decode(BackupArchive.encode(value))
        XCTAssertEqual(decoded.catalog.progress.first { $0.id == member }?.progress.reading.characterOffset, 320)
    }
    func testZIPMemberReadingPositionRoundTrip() throws { try archive("zip") }
    func testCBZMemberReadingPositionRoundTrip() throws { try archive("cbz") }
    func testTARMemberReadingPositionRoundTrip() throws { try archive("tar") }
    func testEveryUIVideoHoldRateRoundTripsIncludingDisabledSlowRates() throws {
        for rate in VideoGestureRules.holdRates {
            var value = BackupTestFixtures.payload(); value.preferences["video_hold_rate"] = .integer(rate)
            try roundTrip(value)
            let name = "LocalViewer.hold." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
            defaults.set(rate, forKey: "video_hold_rate")
            XCTAssertEqual(try BackupPreferences.capture(defaults)["video_hold_rate"], .integer(rate))
        }
    }
    func testArchiveMemberTraversalAndUnknownFolderContextsRemainRejected() {
        for member in ["../escape", "/escape", "a//b", "", "a/./b", "a\\b"] {
            XCTAssertThrowsError(try BackupValidation.resource(ResourceID(sourceID: ResourceID.importedSource, objectID: UUID().uuidString + "#" + member)))
        }
        for key in ["unknown:value", "history:999", "library:false:true:99:false", "series:", "trash:../escape"] { XCTAssertThrowsError(try FolderPreferences.validateKey(key)) }
    }
}

final class FinalMediaRepairTests: XCTestCase {
    private func repair(_ name: String, interrupted: Bool = false, directory: Bool = false) throws {
        try BackupTestFixtures.root { root in
            let restored = try RestorePlan.make(current: BackupPayload(), incoming: BackupTestFixtures.payload(), mode: .replace)
            let book = try XCTUnwrap(restored.books.first)
            try LibraryJournal.writeIndex(restored.books, root: root)
            let stageID = UUID(), data = Data("Original media bytes".utf8)
            let source = root.appendingPathComponent("Staging").appendingPathComponent(stageID.uuidString).appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            let incoming = source.appendingPathComponent(name)
            if directory {
                try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
                try data.write(to: incoming.appendingPathComponent("page.txt"))
            } else { try data.write(to: incoming) }
            XCTAssertEqual(RestoreSummary.missingMedia(restored.books, root: root), 1)
            if interrupted {
                XCTAssertThrowsError(try LibraryJournal.matchingImport(fingerprint: book.fingerprint, stagingID: stageID, incomingName: name, books: restored.books, root: root, checkpoint: { throw BackupFailure.invalid }))
                XCTAssertEqual(try LibraryJournal.recoverPending(root: root), restored.books)
            } else {
                XCTAssertEqual(try LibraryJournal.matchingImport(fingerprint: book.fingerprint, stagingID: stageID, incomingName: name, books: restored.books, root: root), book)
            }
            let target = root.appendingPathComponent("Library").appendingPathComponent(book.id.uuidString).appendingPathComponent("source").appendingPathComponent(book.sourceName)
            XCTAssertEqual(try Data(contentsOf: directory ? target.appendingPathComponent("page.txt") : target), data)
            XCTAssertEqual(RestoreSummary.missingMedia(restored.books, root: root), 0)
            XCTAssertEqual(restored.catalog.favorites, [.imported(book.id)])
            let coldBooks = try JSONDecoder().decode([Book].self, from: Data(contentsOf: root.appendingPathComponent("library.json")))
            XCTAssertEqual(coldBooks[0].id, book.id); XCTAssertEqual(coldBooks[0].progress, book.progress)
            XCTAssertNil(try LibraryJournal.recoverPending(root: root))
            // A repeated download/import deduplicates only after an actual file exists.
            XCTAssertEqual(try LibraryJournal.matchingImport(fingerprint: book.fingerprint, stagingID: UUID(), incomingName: name, books: coldBooks, root: root), book)
        }
    }
    func testRestoreThenImportSameNamedOriginalIsActuallyReadable() throws { try repair("synthetic.txt") }
    func testRestoreThenImportRenamedOriginalPreservesUUIDAndProgress() throws { try repair("renamed-original.txt") }
    func testInterruptedReattachmentRecoversIdempotently() throws { try repair("download-cache.txt", interrupted: true) }
    func testDownloadedOriginalUsesSameReattachmentTransaction() throws { try repair("remote-download-cache") }
    func testRestoredGalleryCanReattachDirectoryOriginal() throws { try repair("renamed-gallery", directory: true) }
    func testCrashAfterOriginalMoveBeforeIndexCommitRecoversReadableOriginal() throws {
        try BackupTestFixtures.root { root in
            let book = BackupTestFixtures.book(), stageID = UUID(), bytes = Data("original".utf8)
            let destination = root.appendingPathComponent("Library").appendingPathComponent(book.id.uuidString).appendingPathComponent("source")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try bytes.write(to: destination.appendingPathComponent(book.sourceName))
            let operation = LibraryJournal.Operation(kind: .rehydrate, id: book.id, next: [book], stagingID: stageID)
            try LibraryJournal.write(operation, to: root.appendingPathComponent("operations.json"))
            XCTAssertEqual(try LibraryJournal.recoverPending(root: root), [book])
            XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent(book.sourceName)), bytes)
            XCTAssertNil(try LibraryJournal.recoverPending(root: root))
        }
    }
}

final class FinalAutomaticHistoryTests: XCTestCase {
    private func item(_ source: SourceKind, kind: MediaKind = .audio) -> MediaItem {
        MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: UUID(), objectID: "private/path/media.flac"), relativePath: "private/path/media.flac"), title: "Sensitive media", kind: kind, sourceKind: source, size: 1, modified: .distantPast, capabilities: .localReadOnly)
    }
    func testDisabledHistoryWritesNeitherNavigationNorMediaTagsForAnySource() throws {
        try BackupTestFixtures.root { root in
            let name = "LocalViewer.history." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
            let authorization = HistoryAuthorization(); var policy = HistoryPolicy(); policy.enabled = false; authorization.set(policy)
            let navigation = NavigationPersistence(defaults: defaults, authorization: authorization)
            let tags = PlaybackTagPersistence(root: root, authorization: authorization)
            for source in [SourceKind.files, .smb, .webDAV, .plex, .emby, .jellyfin, .navidrome] {
                navigation.save(Data("sensitive navigation".utf8))
                for kind in [MediaKind.audio, .video] { try tags.record(MusicTags(title: "Private title", artist: "Private artist"), item: item(source, kind: kind), generation: authorization.generation) }
            }
            XCTAssertNil(defaults.data(forKey: "navigation.v1")); XCTAssertNil(navigation.read())
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("tags.json").path))
        }
    }
    func testReenableDoesNotFlushDeniedNavigationOrAsyncTagResults() throws {
        try BackupTestFixtures.root { root in
            let name = UUID().uuidString, gate = HistoryAuthorization()
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
            var policy = HistoryPolicy(); policy.enabled = false; gate.set(policy)
            let navigation = NavigationPersistence(defaults: defaults, authorization: gate), tags = PlaybackTagPersistence(root: root, authorization: gate)
            let denied = gate.generation
            policy.enabled = true; gate.set(policy)
            navigation.save(Data("disabled interval path".utf8))
            try tags.record(MusicTags(title: "disabled interval title"), item: item(.files), generation: denied)
            XCTAssertNil(defaults.data(forKey: "navigation.v1")); XCTAssertTrue(tags.values.isEmpty)
            navigation.resetGeneration(); navigation.save(Data("fresh path".utf8))
            XCTAssertEqual(defaults.data(forKey: "navigation.v1"), Data("fresh path".utf8))
        }
    }
    func testAuthorizedMetadataRemainsDurableAndVolatileTagsNeverJoinIt() throws {
        try BackupTestFixtures.root { root in
            let gate = HistoryAuthorization()
            let store = PlaybackTagPersistence(root: root, authorization: gate)
            let allowed = item(.files)
            try store.record(MusicTags(title: "Allowed"), item: allowed, generation: gate.generation)
            var policy = HistoryPolicy(); policy.excludedSources = [.smb]; gate.set(policy)
            let excludedStore = PlaybackTagPersistence(root: root, authorization: gate)
            try excludedStore.record(MusicTags(title: "Private SMB"), item: item(.smb), generation: gate.generation)
            let cold = PlaybackTagPersistence(root: root, authorization: gate)
            XCTAssertEqual(cold.values.count, 1); XCTAssertEqual(cold.values[allowed.id]?.title, "Allowed")
        }
    }
    func testSourceCategoryExclusionAlsoBlocksAutomaticNavigation() throws {
        let gate = HistoryAuthorization(); var policy = HistoryPolicy(); policy.excludedSources = [.smb]; gate.set(policy)
        XCTAssertFalse(gate.permitsNavigation(generation: gate.generation))
        policy = HistoryPolicy(); policy.recordDirectories = false; gate.set(policy)
        XCTAssertFalse(gate.permitsNavigation(generation: gate.generation))
    }
}

final class FinalRestoreSafetyTests: XCTestCase {
    func testOversizedCurrentSnapshotFailsBeforeAnyTransferStagingChanges() throws {
        try BackupTestFixtures.root { root in
            let staging = root.appendingPathComponent("upload.staged"), bytes = Data("active transfer bytes".utf8)
            try bytes.write(to: staging)
            try Data(repeating: 42, count: BackupArchive.maximumBytes / 2 + 1).write(to: root.appendingPathComponent("library.json"))
            XCTAssertThrowsError(try RestoreTransaction.snapshot(root: root, preferences: [:], credentials: []))
            XCTAssertEqual(try Data(contentsOf: staging), bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(RestoreTransaction.journalName).path))
        }
    }
    func testUnfinishedTransferExplicitlyBlocksRestoreWithoutCancellingIt() throws {
        let files = try RestoreTransaction.files(BackupPayload())
        let snapshot = RestoreSnapshot(files: [:], absent: RestoreTransaction.filenames, preferences: [:], credentials: [])
        XCTAssertThrowsError(try RestoreTransaction.preflight(files: files, snapshot: snapshot, unfinishedTransfers: true))
        XCTAssertNoThrow(try RestoreTransaction.preflight(files: files, snapshot: snapshot))
    }
    func testFinalTargetCapacityIsCheckedBeforeJournalExists() throws {
        var files = try RestoreTransaction.files(BackupPayload())
        files["music-queue-v1.json"] = Data(repeating: 32, count: BackupArchive.maximumBytes + 1)
        let snapshot = RestoreSnapshot(files: [:], absent: RestoreTransaction.filenames, preferences: [:], credentials: [])
        XCTAssertThrowsError(try RestoreTransaction.preflight(files: files, snapshot: snapshot))
    }
    func testRollbackEncodingExpansionIsPreflighted() throws {
        let snapshot = RestoreSnapshot(files: [:], absent: RestoreTransaction.filenames, preferences: ["theme.configuration.v1": .data(Data(repeating: 1, count: 49 * 1024 * 1024))], credentials: [])
        XCTAssertThrowsError(try RestoreTransaction.preflight(files: RestoreTransaction.files(BackupPayload()), snapshot: snapshot))
    }
    func testConcurrentRestoreLeaseRejectsBeforeFirstSuspensionAndAllowsRetry() async throws {
        try await MainActor.run {
            let gate = RestoreLease(), first = try gate.acquire()
            XCTAssertThrowsError(try gate.acquire())
            gate.release(UUID()); XCTAssertThrowsError(try gate.acquire())
            gate.release(first); let second = try gate.acquire(); XCTAssertNotEqual(first, second); gate.release(second)
        }
    }
    func testMatchingTransactionKeySurvivesFailureAndClearsAfterRecovery() throws {
        try BackupTestFixtures.root { root in
            let id = UUID(), key = try BackupCrypto.random(32)
            var slot = try RestoreKeyRecord(transactionID: id, key: key).encoded()
            var snapshot = try RestoreTransaction.snapshot(root: root, preferences: [:], credentials: []); snapshot.transactionID = id
            let files = try RestoreTransaction.files(BackupTestFixtures.payload())
            try RestoreTransaction.commit(root: root, files: files, snapshot: snapshot, key: key, applyPrivate: {}, restorePrivate: { _ in }, retainJournal: true)
            try RestoreKeyRecord.clearIfFinished(root: root) { slot = "" }; XCTAssertFalse(slot.isEmpty)
            let record = try RestoreKeyRecord.decode(slot)
            XCTAssertEqual(record.transactionID, id); XCTAssertEqual(record.key, key)
            XCTAssertThrowsError(try RestoreTransaction.recover(root: root, key: key, transactionID: UUID(), restorePrivate: { _ in XCTFail() }))
            XCTAssertFalse(slot.isEmpty)
            try RestoreTransaction.recover(root: root, key: key, transactionID: record.transactionID, restorePrivate: { _ in })
            try RestoreKeyRecord.clearIfFinished(root: root) { slot = "" }; XCTAssertTrue(slot.isEmpty)
            try RestoreTransaction.recover(root: root, key: key, transactionID: id, restorePrivate: { _ in XCTFail() })
        }
    }
    func testSuccessfulCommitAndOrphanStartupClearKeyOnlyAfterJournalRemoval() throws {
        try BackupTestFixtures.root { root in
            let key = try BackupCrypto.random(32), snapshot = try RestoreTransaction.snapshot(root: root, preferences: [:], credentials: [])
            var cleared = false
            try RestoreTransaction.commit(root: root, files: RestoreTransaction.files(BackupPayload()), snapshot: snapshot, key: key, applyPrivate: {}, restorePrivate: { _ in })
            try RestoreKeyRecord.clearIfFinished(root: root) { cleared = true }; XCTAssertTrue(cleared)
            cleared = false
            try RestoreKeyRecord.clearIfFinished(root: root) { cleared = true }; XCTAssertTrue(cleared)
            XCTAssertEqual(try RestoreKeyRecord.decode(key.base64EncodedString()).transactionID, RestoreKeyRecord.legacyID)
        }
    }
}

final class FinalPartitionTests: XCTestCase {
    private func selected(_ name: String) -> BackupSelection {
        var options = BackupSelection(); options.settings = name == "settings"; options.library = name == "library"
        options.history = name == "history"; options.progress = name == "progress"; options.favorites = name == "favorites"
        options.sources = name == "sources"; options.music = name == "music"; options.credentials = name == "credentials"
        return options
    }
    private func payload() throws -> BackupPayload {
        var value = BackupTestFixtures.payload(), source = NetworkSource()
        source.name = "Synthetic source"; source.address = "https://probe.invalid/dav/"
        value.networkSources = [source]
        let item = MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: source.id, objectID: "linked"), relativePath: "linked"), title: "Linked", kind: .audio, sourceKind: source.kind, size: 1, modified: .distantPast, capabilities: .localReadOnly, book: value.books[0])
        value.networkLinks = [item]
        let local = LocalSource(id: UUID(), name: "Files", bookmark: Data(), availability: .revoked, libraryRole: true)
        value.catalog.sources = [local]
        var external = item; external.sourceKind = .files; external.location = ResourceLocation(resource: ResourceID(sourceID: local.id, objectID: "linked"), relativePath: "linked")
        value.catalog.externalItems = [external]
        value.remotePlayback = [try RemotePlaybackDescriptor(RemoteEntry(id: "remote", title: "Private remote title", path: "private/remote.flac", kind: .audio), sourceID: source.id)]
        value.playlists = [SavedMusicPlaylist(name: "Saved", entries: [.whole(item)])]; value.queue.replace([.whole(item)], start: nil)
        return value
    }
    private func partition(_ name: String) throws {
        var current = try payload()
        current.networkLinks[0].book?.progress.realPage = 1
        current.catalog.externalItems[0].book?.progress.realPage = 2
        current.queue.mapEntries { var entry = $0; entry.item.book?.progress.realPage = 4; return entry }
        current.playlists[0].entries[0].item.book?.progress.realPage = 5
        let incoming = BackupPayload().selected(selected(name))
        let result = try RestorePlan.make(current: current, incoming: incoming, mode: .replace)
        if name != "library" { XCTAssertEqual(result.books.map(\.id), current.books.map(\.id)); XCTAssertEqual(result.catalog.externalItems, current.catalog.externalItems); XCTAssertEqual(result.networkLinks, current.networkLinks) }
        if name != "sources" { XCTAssertEqual(result.networkSources, current.networkSources); XCTAssertEqual(result.catalog.sources, current.catalog.sources) }
        if name != "music" { XCTAssertEqual(result.queue, current.queue); XCTAssertEqual(result.playlists, current.playlists) }
        if name != "history" { XCTAssertEqual(result.catalog.history, current.catalog.history); XCTAssertEqual(result.remotePlayback, current.remotePlayback) }
        if name != "favorites" { XCTAssertEqual(result.catalog.favorites, current.catalog.favorites) }
        if name != "progress" { XCTAssertEqual(result.catalog.progress, current.catalog.progress) }
        if name != "settings" { XCTAssertEqual(result.preferences, current.preferences) }
    }
    func testSettingsOnlyReplacementPreservesOtherPartitions() throws { try partition("settings") }
    func testLibraryOnlyReplacementPreservesNetworkAssociationsAndSources() throws { try partition("library") }
    func testHistoryOnlyReplacementPreservesOtherPartitions() throws { try partition("history") }
    func testProgressOnlyReplacementPreservesOtherPartitions() throws { try partition("progress") }
    func testFavoritesOnlyReplacementPreservesOtherPartitions() throws { try partition("favorites") }
    func testSourcesOnlyReplacementPreservesExternalLibraryAndRequiredGrants() throws { try partition("sources") }
    func testMusicOnlyReplacementPreservesOtherPartitions() throws { try partition("music") }
    func testCredentialsOnlyReplacementPreservesOtherPartitions() throws { try partition("credentials") }
    func testDefaultExportExcludesRemotePlaybackNamesAndPaths() throws {
        let value = try payload().selected(BackupSelection())
        XCTAssertTrue(value.remotePlayback.isEmpty)
        let bytes = try BackupArchive.encode(value)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("Private remote title"))
    }
    func testDisabledHistoryAndProgressScrubEveryNestedBook() throws {
        var options = BackupSelection(); options.progress = false
        let value = try payload().selected(options)
        let books = value.books + (value.catalog.externalItems + value.networkLinks).compactMap(\.book) + value.queue.entries.compactMap { $0.item.book }
        for book in books + value.playlists.flatMap({ $0.entries.compactMap { $0.item.book } }) { XCTAssertNil(book.lastRead); XCTAssertEqual(book.progress, ReadingProgress()) }
        XCTAssertEqual(try BackupArchive.decode(BackupArchive.encode(value)), value)
    }
    func testMusicMergePreservesCurrentQueueInsteadOfReplacingIt() throws {
        let current = try payload(), incoming = try payload().selected(selected("music"))
        let result = try RestorePlan.make(current: current, incoming: incoming, mode: .merge)
        XCTAssertEqual(result.queue.entries.count, 2); XCTAssertEqual(result.queue.currentID, current.queue.currentID)
        XCTAssertEqual(result.playlists.count, 2)
    }
    func testLibraryAndSourcesReplacementRetainsUnselectedPlaybackHistoryAndItsSource() throws {
        var current = try payload(); current.networkLinks = []
        var options = selected("library"); options.sources = true
        let result = try RestorePlan.make(current: current, incoming: BackupPayload().selected(options), mode: .replace)
        XCTAssertEqual(result.remotePlayback, current.remotePlayback)
        XCTAssertEqual(result.networkSources, current.networkSources)
    }
    func testPreviewCountsOnlyAssociationsOwnedBySelectedCombination() throws {
        let current = try payload()
        XCTAssertEqual(RestorePlan.affectedAssociations(current: current, incoming: current.selected(selected("library")), mode: .replace), 0)
        XCTAssertEqual(RestorePlan.affectedAssociations(current: current, incoming: current, mode: .replace), 3)
        XCTAssertEqual(RestorePlan.affectedAssociations(current: current, incoming: current, mode: .merge), 3)
    }
    func testDeletePlayedSourceLegacyOrphanIsFilteredForDefaultAndFullBackup() throws {
        try BackupTestFixtures.root { root in
            var value = try payload()
            try LibraryJournal.write(value.remotePlayback, to: root.appendingPathComponent("network-playback-v1.json"))
            value.networkSources = []; value.networkLinks = []
            value.remotePlayback = try PersistentState.playback(root: root, sources: value.networkSources)
            for history in [false, true] { value.selection.history = history; XCTAssertNoThrow(try BackupArchive.decode(BackupArchive.encode(value))) }
        }
    }
}

final class FinalColdLaunchMigrationTests: XCTestCase {
    func testLargeRestoredQueueSurvivesColdReadBeyondOldSixteenMiBLimit() throws {
        try BackupTestFixtures.root { root in
            var book = BackupTestFixtures.book(); book.title = String(repeating: "x", count: 15000)
            let base = try XCTUnwrap(LegacyLibraryMigration.items([book]).first)
            var value = BackupPayload()
            let entries = (0..<1200).map { index -> PlaybackEntry in var item = base; item.title = String(repeating: "m", count: 1000); var entry = PlaybackEntry.whole(item); entry.id = "queue-\(index)"; return entry }
            value.queue.replace(entries, start: entries[777].id)
            let files = try RestoreTransaction.files(value)
            XCTAssertGreaterThan(try XCTUnwrap(files["music-queue-v1.json"]).count, 16 * 1024 * 1024)
            let snapshot = try RestoreTransaction.snapshot(root: root, preferences: [:], credentials: [])
            try RestoreTransaction.commit(root: root, files: files, snapshot: snapshot, key: BackupCrypto.random(32), applyPrivate: {}, restorePrivate: { _ in })
            let cold = try PersistentState.read(MusicQueue.self, root: root, name: "music-queue-v1.json", fallback: MusicQueue())
            XCTAssertEqual(cold, value.queue)
        }
    }
    func testLargeNetworkSourceFileSurvivesColdReadBeyondOldFourMiBLimit() throws {
        try BackupTestFixtures.root { root in
            var value = BackupPayload()
            value.networkSources = (0..<1024).map { _ in
                var source = NetworkSource(); source.name = "Network source"
                source.address = "https://probe.invalid/" + String(repeating: "n", count: 3900)
                source.subpath = String(repeating: "s", count: 600)
                return source
            }
            let files = try RestoreTransaction.files(value)
            XCTAssertGreaterThan(try XCTUnwrap(files["network-sources-v1.json"]).count, 4 * 1024 * 1024)
            let snapshot = try RestoreTransaction.snapshot(root: root, preferences: [:], credentials: [])
            try RestoreTransaction.commit(root: root, files: files, snapshot: snapshot, key: BackupCrypto.random(32), applyPrivate: {}, restorePrivate: { _ in })
            XCTAssertEqual(try PersistentState.read([NetworkSource].self, root: root, name: "network-sources-v1.json", fallback: []), value.networkSources)
        }
    }
    func testLargeNetworkLinksSurviveRestorationAndColdReadBeyondSixteenMiB() throws {
        try BackupTestFixtures.root { root in
            var source = NetworkSource(); source.name = "Source"; source.address = "https://probe.invalid/"
            var book = BackupTestFixtures.book(); book.title = String(repeating: "b", count: 15000)
            var value = BackupPayload(); value.networkSources = [source]
            value.networkLinks = (0..<1200).map { index in
                MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: source.id, objectID: "item-\(index)"), relativePath: "item-\(index)"), title: "Linked book", kind: .text, sourceKind: source.kind, size: 1, modified: .distantPast, capabilities: .localReadOnly, book: book)
            }
            let files = try RestoreTransaction.files(value)
            XCTAssertGreaterThan(files["network-library-links-v1.json"]!.count, 16 * 1024 * 1024)
            try RestoreTransaction.commit(root: root, files: files, snapshot: RestoreTransaction.snapshot(root: root, preferences: [:], credentials: []), key: BackupCrypto.random(32), applyPrivate: {}, restorePrivate: { _ in })
            XCTAssertEqual(try PersistentState.read([MediaItem].self, root: root, name: "network-library-links-v1.json", fallback: []), value.networkLinks)
        }
    }
    func testLargePlaylistsSurviveRestorationAndColdReadBeyondThirtyTwoMiB() throws {
        try BackupTestFixtures.root { root in
            var book = BackupTestFixtures.book(); book.title = String(repeating: "b", count: 15000)
            let item = try XCTUnwrap(LegacyLibraryMigration.items([book]).first)
            let entries = (0..<1200).map { index -> PlaybackEntry in var entry = PlaybackEntry.whole(item); entry.id = "entry-\(index)"; return entry }
            var value = BackupPayload(); value.playlists = [SavedMusicPlaylist(name: "Large", entries: entries)]
            let files = try RestoreTransaction.files(value)
            XCTAssertGreaterThan(files["music-playlists-v1.json"]!.count, 32 * 1024 * 1024)
            try RestoreTransaction.commit(root: root, files: files, snapshot: RestoreTransaction.snapshot(root: root, preferences: [:], credentials: []), key: BackupCrypto.random(32), applyPrivate: {}, restorePrivate: { _ in })
            XCTAssertEqual(try PersistentState.read([SavedMusicPlaylist].self, root: root, name: "music-playlists-v1.json", fallback: []), value.playlists)
        }
    }
    func testLargePlaybackIndexSurvivesRestorationAndColdReadBeyondSixteenMiB() throws {
        try BackupTestFixtures.root { root in
            var source = NetworkSource(); source.name = "Source"; source.address = "https://probe.invalid/"
            var value = BackupPayload(); value.networkSources = [source]
            value.remotePlayback = try (0..<18_000).map { index in try RemotePlaybackDescriptor(RemoteEntry(id: "entry-\(index)", title: String(repeating: "t", count: 1000), path: "media-\(index).mp3", kind: .audio), sourceID: source.id) }
            let files = try RestoreTransaction.files(value)
            XCTAssertGreaterThan(files["network-playback-v1.json"]!.count, 16 * 1024 * 1024)
            try RestoreTransaction.commit(root: root, files: files, snapshot: RestoreTransaction.snapshot(root: root, preferences: [:], credentials: []), key: BackupCrypto.random(32), applyPrivate: {}, restorePrivate: { _ in })
            XCTAssertEqual(try PersistentState.playback(root: root, sources: [source]), value.remotePlayback)
        }
    }
    func testStage1LongPDFAndSixtyFourMiBTextPositionRemainLossless() throws {
        try BackupTestFixtures.root { root in
            var pdf = BackupTestFixtures.book(), text = BackupTestFixtures.book()
            pdf.kind = .pdf; pdf.sourceName = "long.pdf"; pdf.pageCount = 90_001; pdf.progress.realPage = 90_000
            text.progress.characterOffset = 64 * 1024 * 1024; text.progress.chapterOffset = 64 * 1024 * 1024
            try LibraryJournal.write([pdf, text], to: root.appendingPathComponent("library.json"))
            let original = try Data(contentsOf: root.appendingPathComponent("library.json"))
            let migrated = try MigrationRules.books(root: root)
            XCTAssertEqual(migrated, [pdf, text])
            let catalog = try MigrationRules.run(root: root, catalog: CatalogSnapshot(), books: migrated)
            XCTAssertEqual(catalog.progress.first { $0.id == .imported(pdf.id) }?.progress.reading.realPage, 90_000)
            XCTAssertEqual(catalog.progress.first { $0.id == .imported(text.id) }?.progress.reading.characterOffset, 64 * 1024 * 1024)
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("stage1-original-library.json")), original)
        }
    }
    func testInterruptedStage1IndexWriteChoosesNewerLibraryEvenAfterBackwardsSeek() throws {
        try BackupTestFixtures.root { root in
            var book = BackupTestFixtures.book(); book.progress.realPage = 1
            try LibraryJournal.write([book], to: root.appendingPathComponent("library.json"))
            try LibraryJournal.write([book.id.uuidString: ReadingProgress(realPage: 8)], to: root.appendingPathComponent("progress.json"))
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: root.appendingPathComponent("progress.json").path)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 200)], ofItemAtPath: root.appendingPathComponent("library.json").path)
            XCTAssertEqual(try MigrationRules.books(root: root)[0].progress.realPage, 1)
        }
    }
    func testMergedLegacyModeProgressOverLimitRetainsOriginalBytesAndDefaults() throws {
        try BackupTestFixtures.root { root in
            let keys = (0..<100_000).map { index in "epub_progress_true_" + String(format: "00000000-0000-0000-0000-%012d", index) }
            let values = Dictionary(uniqueKeysWithValues: keys.map { ($0, ReadingProgress()) })
            let url = root.appendingPathComponent(ReaderModeProgressStore.filename)
            try LibraryJournal.write(values, to: url); let original = try Data(contentsOf: url)
            let name = UUID().uuidString, key = "epub_progress_false_" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
            let data = try JSONEncoder().encode(ReadingProgress(realPage: 2)); defaults.set(data, forKey: key)
            XCTAssertThrowsError(try ReaderModeProgressStore(root: root, defaults: defaults))
            XCTAssertEqual(defaults.data(forKey: key), data); XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }
}
