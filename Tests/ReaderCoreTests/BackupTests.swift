import XCTest
@testable import ReaderCore

enum BackupTestFixtures {
    static let password = "Backup-password-4!"
    static func book(_ id: UUID = UUID()) -> Book {
        Book(id: id, title: "Synthetic book", kind: .text, sourceName: "synthetic.txt", fingerprint: "fixture", pageCount: 10,
             imported: Date(timeIntervalSince1970: 1234), lastRead: Date(timeIntervalSince1970: 5678), progress: ReadingProgress(realPage: 3, chapterIndex: 1, characterOffset: 42, pageFraction: 0.5))
    }
    static func payload() -> BackupPayload {
        var value = BackupPayload(); let book = book()
        value.selection.history = true
        value.books = [book]; value.catalog.history = [HistoryEntry(id: .imported(book.id), date: book.lastRead!, directory: false)]
        value.catalog.favorites = [.imported(book.id)]
        value.catalog.progress = [CatalogProgress(id: .imported(book.id), progress: MediaProgress(reading: book.progress, pageCount: book.pageCount))]
        value.preferences = ["reader_auto_turn_position": .integer(42), "image_auto_turn_mode": .integer(1), "ebook_auto_turn_mode": .integer(2)]
        return value
    }
    static func plaintext(_ value: BackupPayload) throws -> Data {
        let header = BackupArchive.magic + Data(repeating: 0, count: 21)
        let body = try header + JSONEncoder().encode(value)
        return try body + BackupCrypto.digest(body)
    }
    static func root(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }
}
final class BackupTests: XCTestCase {
    func testRestoredCredentialsNeverCrossAccountServerOrShareGenerations() {
        var source = NetworkSource(); source.name = "Synthetic"; source.address = "https://probe.invalid/"; source.serverID = "server"; source.userID = "user"
        XCTAssertTrue(source.sharesCredentialScope(with: source))
        var changed = source; changed.accountReference = UUID(); XCTAssertFalse(source.sharesCredentialScope(with: changed))
        changed = source; changed.userID = "other-user"; XCTAssertFalse(source.sharesCredentialScope(with: changed))
        changed = source; changed.serverID = "other-server"; XCTAssertFalse(source.sharesCredentialScope(with: changed))
        changed = source; changed.share = "other-share"; XCTAssertFalse(source.sharesCredentialScope(with: changed))
        changed = source; changed.subpath = "other-path"; XCTAssertFalse(source.sharesCredentialScope(with: changed))
        changed = source; changed.domain = "other-domain"; XCTAssertFalse(source.sharesCredentialScope(with: changed))
        changed = source; changed.address = "https://other.invalid/"; XCTAssertFalse(source.sharesCredentialScope(with: changed))
    }
    func testPBKDF2MatchesIndependentHashlibReference() throws {
        let key = try BackupCrypto.derive(BackupTestFixtures.password, salt: Data(0..<16))
        XCTAssertEqual(key.map { String(format: "%02x", $0) }.joined(), "260c721cabd2f594f46581f1d61754f8573736866e21239fe29f6d4eed45334e")
    }
    func testEncryptedRoundTripAllPartitions() throws {
        let payload = BackupTestFixtures.payload()
        let bytes = try BackupArchive.encode(payload, password: BackupTestFixtures.password)
        XCTAssertEqual(try BackupArchive.decode(bytes, password: BackupTestFixtures.password), payload)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("Synthetic book"))
    }
    func testPlainRoundTripDefaultsExcludeCredentialsAndHistory() throws {
        var value = BackupTestFixtures.payload(); value.selection.history = false
        value.credentials = [BackupCredential(sourceID: UUID(), username: "SENSITIVE-ACCOUNT", password: "SENSITIVE-PASSWORD", token: "SENSITIVE-TOKEN")]
        let bytes = try BackupArchive.encode(value)
        let decoded = try BackupArchive.decode(bytes)
        XCTAssertTrue(decoded.credentials.isEmpty); XCTAssertTrue(decoded.catalog.history.isEmpty)
        XCTAssertNil(decoded.books.first?.lastRead)
        for text in ["SENSITIVE-ACCOUNT", "SENSITIVE-PASSWORD", "SENSITIVE-TOKEN"] { XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains(text)) }
    }
    func testExplicitEncryptedCredentialRoundTrip() throws {
        var value = BackupTestFixtures.payload()
        var source = NetworkSource(); source.name = "Synthetic server"; source.address = "https://probe.invalid/dav/"
        value.networkSources = [source]; value.selection.credentials = true
        value.credentials = [BackupCredential(sourceID: source.id, username: "SENSITIVE-ACCOUNT", password: "SENSITIVE-PASSWORD", token: "SENSITIVE-TOKEN")]
        let bytes = try BackupArchive.encode(value, password: BackupTestFixtures.password)
        XCTAssertEqual(try BackupArchive.decode(bytes, password: BackupTestFixtures.password), value)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("SENSITIVE-PASSWORD"))
        XCTAssertThrowsError(try BackupArchive.encode(value))
    }
    func testWrongPasswordRejectsWithoutProducingPayload() throws {
        let bytes = try BackupArchive.encode(BackupTestFixtures.payload(), password: BackupTestFixtures.password)
        XCTAssertThrowsError(try BackupArchive.decode(bytes, password: "A-different-password!"))
        XCTAssertThrowsError(try BackupArchive.decode(bytes))
    }
    func testTamperedCiphertextAndTagReject() throws {
        let archive = try BackupArchive.encode(BackupTestFixtures.payload(), password: BackupTestFixtures.password)
        for offset in [45, archive.count - 1] {
            var corrupt = archive; corrupt[offset] ^= 1
            XCTAssertThrowsError(try BackupArchive.decode(corrupt, password: BackupTestFixtures.password))
        }
    }
    func testPlainChecksumRejectsMutationAndTrailingBytes() throws {
        let bytes = try BackupArchive.encode(BackupTestFixtures.payload())
        var corrupt = bytes; corrupt[50] ^= 1
        XCTAssertThrowsError(try BackupArchive.decode(corrupt)); XCTAssertThrowsError(try BackupArchive.decode(bytes + Data([0])))
    }
    func testTruncatedAndMissingAuthenticatedEndReject() throws {
        let bytes = try BackupArchive.encode(BackupTestFixtures.payload(), password: BackupTestFixtures.password)
        for size in [0, 8, 29, bytes.count - 32, bytes.count - 1] {
            XCTAssertThrowsError(try BackupArchive.decode(Data(bytes.prefix(size)), password: BackupTestFixtures.password))
        }
        XCTAssertThrowsError(try BackupArchive.decode(bytes + Data([0]), password: BackupTestFixtures.password))
    }
    func testChunksAreOrderedAndCannotBeDuplicated() throws {
        var value = BackupTestFixtures.payload()
        value.catalog.folders = Dictionary(uniqueKeysWithValues: (0..<5000).map { (ResourceID.importedSource.uuidString + ":folder\($0)", FolderPreferences()) })
        let bytes = try BackupArchive.encode(value, password: BackupTestFixtures.password)
        XCTAssertEqual(try BackupArchive.decode(bytes, password: BackupTestFixtures.password), value)
        let length = bytes[29..<33].reduce(0) { ($0 << 8) | Int($1) }
        var duplicate = Data(bytes.prefix(33 + length)); duplicate += bytes[29..<(33 + length)]; duplicate += bytes.dropFirst(33 + length)
        XCTAssertThrowsError(try BackupArchive.decode(duplicate, password: BackupTestFixtures.password))
    }
    func testMagicSchemaModeAndKDFBounds() throws {
        var bytes = try BackupArchive.encode(BackupTestFixtures.payload())
        bytes[0] ^= 1; XCTAssertThrowsError(try BackupArchive.decode(bytes))
        bytes = try BackupArchive.encode(BackupTestFixtures.payload()); bytes[8] = 255; XCTAssertThrowsError(try BackupArchive.decode(bytes))
        var payload = BackupTestFixtures.payload(); payload.schemaVersion = 2
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(payload)))
        XCTAssertThrowsError(try BackupCrypto.derive(BackupTestFixtures.password, salt: Data(repeating: 0, count: 16), rounds: 1))
        XCTAssertThrowsError(try BackupCrypto.derive(BackupTestFixtures.password, salt: Data(repeating: 0, count: 15)))
    }
    func testPasswordStrengthAndByteBounds() {
        for password in ["short", String(repeating: "a", count: 30), String(repeating: " ", count: 20), "bad\0password-444", String(repeating: "abcd", count: 300)] {
            XCTAssertThrowsError(try BackupCrypto.checkPassword(password))
        }
        XCTAssertNoThrow(try BackupCrypto.checkPassword("口令备份：四种不同字符123"))
    }
    func testRandomSaltsNoncesAndIndependentAAD() throws {
        let key = try BackupCrypto.random(32), plain = Data("fixture".utf8), aad = Data("v1".utf8)
        let first = try BackupCrypto.seal(plain, key: key, aad: aad), second = try BackupCrypto.seal(plain, key: key, aad: aad)
        XCTAssertNotEqual(first, second)
        XCTAssertThrowsError(try BackupCrypto.open(first, key: key, aad: Data("v2".utf8)))
        XCTAssertThrowsError(try BackupCrypto.open(first, key: BackupCrypto.random(32), aad: aad))
    }
    func testEmptyAuthenticatedTerminalRecord() throws {
        let key = try BackupCrypto.random(32), aad = Data([255])
        let box = try BackupCrypto.seal(Data(), key: key, aad: aad)
        XCTAssertEqual(box.count, 28); XCTAssertEqual(try BackupCrypto.open(box, key: key, aad: aad), Data())
    }
    func testUnsafePathsUUIDAndProgressRejectBeforePlanning() throws {
        var value = BackupTestFixtures.payload(); value.books[0].sourceName = "../escape.txt"
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(value)))
        value = BackupTestFixtures.payload(); value.books[0].progress.pageFraction = -0.1
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(value)))
        value = BackupTestFixtures.payload(); value.catalog.favorites = [ResourceID(sourceID: ResourceID.importedSource, objectID: "invalid")]
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(value)))
        value = BackupTestFixtures.payload(); value.preferences["password"] = .string("forbidden")
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(value)))
    }
    func testDuplicateBooksSourcesAndInvalidEnumsReject() throws {
        var value = BackupTestFixtures.payload(); value.books += value.books
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(value)))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(BackupTestFixtures.payload())) as? [String: Any])
        var books = try XCTUnwrap(object["books"] as? [[String: Any]]); books[0]["kind"] = "future-invalid"; object["books"] = books
        let header = BackupArchive.magic + Data(repeating: 0, count: 21)
        let raw = try header + JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try BackupArchive.decode(raw + BackupCrypto.digest(raw)))
    }
    func testBookmarksAreStrippedAndRestoreRequiresReauthorization() throws {
        var value = BackupTestFixtures.payload()
        value.catalog.sources = [LocalSource(id: UUID(), name: "Synthetic folder", bookmark: Data("DEVICE-BOUND-GRANT".utf8), availability: .available, libraryRole: true)]
        let decoded = try BackupArchive.decode(BackupArchive.encode(value))
        XCTAssertTrue(decoded.catalog.sources[0].bookmark.isEmpty); XCTAssertEqual(decoded.catalog.sources[0].availability, .revoked)
    }
    func testPartitionsAreBindingForHandAuthoredArchives() throws {
        var value = BackupTestFixtures.payload(); value.selection.history = false
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(value)))
        value = BackupTestFixtures.payload(); value.selection.settings = false
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(value)))
    }
    func testOversizedDataAndFilesReject() throws {
        XCTAssertThrowsError(try BackupArchive.decode(Data(repeating: 0, count: BackupArchive.maximumBytes + 1)))
        try BackupTestFixtures.root { root in
            let file = root.appendingPathComponent("bounded")
            XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
            let handle = try FileHandle(forWritingTo: file); try handle.truncate(atOffset: UInt64(BackupArchive.maximumBytes + 1)); try handle.close()
            XCTAssertThrowsError(try BackupArchive.read(file))
        }
    }
    func testMergeAndReplaceApplyOnlySelectedPartitions() throws {
        let current = BackupTestFixtures.payload(), incoming = BackupTestFixtures.payload()
        XCTAssertEqual(try RestorePlan.make(current: current, incoming: incoming, mode: .merge).books.count, 2)
        XCTAssertEqual(try RestorePlan.make(current: current, incoming: incoming, mode: .replace).books.count, 1)
        var selection = BackupSelection(); selection.library = false; selection.favorites = false; selection.history = false; selection.progress = false
        let result = try RestorePlan.make(current: current, incoming: incoming.selected(selection), mode: .replace)
        XCTAssertEqual(result.books, current.books); XCTAssertEqual(result.catalog.history, current.catalog.history); XCTAssertEqual(result.catalog.favorites, current.catalog.favorites)
    }
    func testConflictingUUIDRejectsAndRecycleBinStatePersists() throws {
        let current = BackupTestFixtures.payload(); var incoming = current
        incoming.books[0].fingerprint = "conflict"
        XCTAssertThrowsError(try RestorePlan.make(current: current, incoming: incoming, mode: .merge))
        incoming = current; incoming.books[0].trashed = true
        XCTAssertEqual(try RestorePlan.make(current: current, incoming: incoming, mode: .replace).books[0].trashed, false)
    }
    func testPreviewCountsReflectSelectedPartitions() {
        let value = BackupTestFixtures.payload(), summary = RestoreSummary(value)
        XCTAssertEqual(summary.books, 1); XCTAssertEqual(summary.histories, 1); XCTAssertEqual(summary.favorites, 1); XCTAssertEqual(summary.progress, 1); XCTAssertEqual(summary.credentials, 0)
        var options = value.selection; options.history = false
        XCTAssertEqual(RestoreSummary(value.selected(options)).histories, 0)
    }
    func testDeepJSONAndCredentialSectionInPlaintextAreRejected() throws {
        let header = BackupArchive.magic + Data(repeating: 0, count: 21)
        let deep = Data((String(repeating: "[", count: 65) + "0" + String(repeating: "]", count: 65)).utf8)
        let body = header + deep
        XCTAssertThrowsError(try BackupArchive.decode(body + BackupCrypto.digest(body)))
        var value = BackupTestFixtures.payload(); value.selection.credentials = true
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(value)))
    }
    func testPlaybackPlaylistsQueueAndAlternateEPUBPositionsRoundTrip() throws {
        var value = BackupTestFixtures.payload(), book = BackupTestFixtures.book()
        book.sourceName = "synthetic.flac"; book.mediaKind = .audio
        let item = try XCTUnwrap(LegacyLibraryMigration.items([book]).first)
        let entry = PlaybackEntry.whole(item)
        value.playlists = [SavedMusicPlaylist(name: "Synthetic playlist", entries: [entry])]
        value.queue.replace([entry], start: entry.id); value.queue.repeatMode = .all
        value.readerModeProgress = ["epub_progress_true_" + book.id.uuidString: ReadingProgress(realPage: 2, chapterID: "OPS/synthetic.xhtml", chapterOffset: 42)]
        let decoded = try BackupArchive.decode(BackupArchive.encode(value))
        XCTAssertEqual(decoded, value)
        var selection = value.selection; selection.progress = false
        XCTAssertTrue(value.selected(selection).readerModeProgress.isEmpty)
    }
    func testNetworkMetadataCannotClaimImportedDeleteCapabilities() throws {
        var value = BackupTestFixtures.payload(), source = NetworkSource()
        source.name = "Synthetic"; source.address = "https://probe.invalid/"; value.networkSources = [source]
        var item = try XCTUnwrap(LegacyLibraryMigration.items(value.books).first)
        item.location = ResourceLocation(resource: ResourceID(sourceID: source.id, objectID: "item"), relativePath: "item")
        value.networkLinks = [item]
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(value)))
        value.networkSources[0].revision = Int.max; value.networkLinks = []
        XCTAssertThrowsError(try BackupArchive.decode(BackupTestFixtures.plaintext(value)))
    }
    func testMissingMediaCountIncludesRecycleBinWithoutChangingFiles() throws {
        try BackupTestFixtures.root { root in
            var book = BackupTestFixtures.book(); book.trashed = true
            XCTAssertEqual(RestoreSummary.missingMedia([book], root: root), 1)
            let folder = root.appendingPathComponent("Trash").appendingPathComponent(book.id.uuidString).appendingPathComponent("source")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent(book.sourceName))
            XCTAssertEqual(RestoreSummary.missingMedia([book], root: root), 0)
        }
    }
    func testAuthorizedRootDirectoryHistoryIsValid() throws {
        var value = BackupTestFixtures.payload()
        value.catalog.history.append(HistoryEntry(id: ResourceID(sourceID: UUID(), objectID: ""), date: Date(), directory: true))
        XCTAssertEqual(try BackupArchive.decode(BackupArchive.encode(value)), value)
    }
    func testValidLiteralFilenameCharactersRemainPortable() throws {
        var value = BackupTestFixtures.payload()
        value.books[0].sourceName = "Synthetic #1: part?.txt"
        let item = try XCTUnwrap(LegacyLibraryMigration.items(value.books).first)
        value.queue.replace([.whole(item)], start: nil)
        XCTAssertEqual(try BackupArchive.decode(BackupArchive.encode(value)), value)
    }
    func testSystemSHA256AndAES256GCMKnownAnswers() throws {
        XCTAssertEqual(try BackupCrypto.digest(Data("abc".utf8)).map { String(format: "%02x", $0) }.joined(), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let ciphertextAndTag = "cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919"
        var bytes = Data(repeating: 0, count: 12)
        var index = ciphertextAndTag.startIndex
        while index < ciphertextAndTag.endIndex {
            let end = ciphertextAndTag.index(index, offsetBy: 2)
            bytes.append(try XCTUnwrap(UInt8(ciphertextAndTag[index..<end], radix: 16))); index = end
        }
        XCTAssertEqual(try BackupCrypto.open(bytes, key: Data(repeating: 0, count: 32), aad: Data()), Data(repeating: 0, count: 16))
    }
}

final class RestoreTransactionTests: XCTestCase {
    func testFailureAtEveryFileAndPrivateCommitRollsBackAllBytes() throws {
        try BackupTestFixtures.root { root in
            let key = try BackupCrypto.random(32)
            for name in RestoreTransaction.filenames { try Data("original".utf8).write(to: root.appendingPathComponent(name)) }
            let old = try RestoreTransaction.snapshot(root: root, preferences: [:], credentials: [])
            let next = Dictionary(uniqueKeysWithValues: RestoreTransaction.filenames.map { ($0, Data("changed".utf8)) })
            for failureAt in 0...RestoreTransaction.filenames.count {
                var restored = false
                XCTAssertThrowsError(try RestoreTransaction.commit(root: root, files: next, snapshot: old, key: key, applyPrivate: {}, restorePrivate: { _ in restored = true }, checkpoint: { if $0 == failureAt { throw BackupFailure.invalid } }))
                XCTAssertTrue(restored)
                for name in RestoreTransaction.filenames { XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(name)), Data("original".utf8)) }
                XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(RestoreTransaction.journalName).path))
            }
        }
    }
    func testCrashRecoveryAndAbsentFilesAreIdempotent() throws {
        try BackupTestFixtures.root { root in
            let key = try BackupCrypto.random(32), old = try RestoreTransaction.snapshot(root: root, preferences: [:], credentials: [])
            let next = try RestoreTransaction.files(BackupTestFixtures.payload())
            try RestoreTransaction.commit(root: root, files: next, snapshot: old, key: key, applyPrivate: {}, restorePrivate: { _ in }, retainJournal: true)
            try RestoreTransaction.recover(root: root, key: key, restorePrivate: { _ in })
            for name in RestoreTransaction.filenames { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path)) }
            XCTAssertNoThrow(try RestoreTransaction.recover(root: root, key: key, restorePrivate: { _ in XCTFail("Must not repeat") }))
        }
    }
    func testRollbackFailureRetainsEncryptedJournalForNextLaunch() throws {
        try BackupTestFixtures.root { root in
            let key = try BackupCrypto.random(32), credential = BackupCredential(sourceID: UUID(), username: "ACCOUNT-SENTINEL", password: "PASSWORD-SENTINEL", token: "TOKEN-SENTINEL")
            let old = try RestoreTransaction.snapshot(root: root, preferences: [:], credentials: [credential])
            XCTAssertThrowsError(try RestoreTransaction.commit(root: root, files: RestoreTransaction.files(BackupTestFixtures.payload()), snapshot: old, key: key, applyPrivate: { throw BackupFailure.invalid }, restorePrivate: { _ in throw BackupFailure.rollback }))
            let bytes = try Data(contentsOf: root.appendingPathComponent(RestoreTransaction.journalName))
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("PASSWORD-SENTINEL"))
            XCTAssertThrowsError(try RestoreTransaction.recover(root: root, key: BackupCrypto.random(32), restorePrivate: { _ in XCTFail("Wrong key cannot touch private state") }))
            var restored: [BackupCredential] = []
            try RestoreTransaction.recover(root: root, key: key, restorePrivate: { restored = $0.credentials })
            XCTAssertEqual(restored, [credential])
        }
    }
    func testUnknownTransactionFilenameRejectsWithoutWriting() throws {
        try BackupTestFixtures.root { root in
            let key = try BackupCrypto.random(32), old = try RestoreTransaction.snapshot(root: root, preferences: [:], credentials: [])
            XCTAssertThrowsError(try RestoreTransaction.commit(root: root, files: ["../outside": Data()], snapshot: old, key: key, applyPrivate: {}, restorePrivate: { _ in }))
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        }
    }
}
