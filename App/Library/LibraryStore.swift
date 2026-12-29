import Foundation
import CryptoKit

actor LibraryStore {
    typealias Operation = LibraryJournal.Operation
    let root: URL
    let covers: URL
    private var books: [Book] = []
    private var historyPolicy = HistoryPolicy()
    private var frozen = false
    let authorization: HistoryAuthorization
    private let manager = FileManager.default
    init(authorization: HistoryAuthorization) throws {
        self.authorization = authorization
        let fm = FileManager.default
        root = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        covers = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Covers", isDirectory: true)
        for name in ["Library", "Trash", "Staging"] { try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true) }
        try fm.createDirectory(at: covers, withIntermediateDirectories: true)
        let documents = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        try fm.createDirectory(at: documents.appendingPathComponent("Imports"), withIntermediateDirectories: true)
        let index = root.appendingPathComponent("library.json")
        books = try LibraryIndex.validated(fm.fileExists(atPath: index.path) ? JSONDecoder().decode([Book].self, from: Data(contentsOf: index)) : [])
        if let recovered = try LibraryJournal.recoverPending(root: root) { books = recovered }
        if !fm.fileExists(atPath: root.appendingPathComponent(MigrationRules.marker).path) {
            books = try MigrationRules.books(root: root)
            try MigrationRules.preserveOriginals(root: root)
        }
        // Incomplete staging copies without a journal were never committed.
        for file in try fm.contentsOfDirectory(at: root.appendingPathComponent("Staging"), includingPropertiesForKeys: nil) { try fm.removeItem(at: file) }
        try LibraryJournal.writeIndex(books, root: root)
    }
    func snapshot() -> [Book] { books }
    func setHistoryPolicy(_ policy: HistoryPolicy) { historyPolicy = policy }
    func sourceURL(_ book: Book) -> URL {
        root.appendingPathComponent(book.trashed ? "Trash" : "Library").appendingPathComponent(book.id.uuidString).appendingPathComponent("source").appendingPathComponent(book.sourceName)
    }
    private func recoverPending() throws {
        if let recovered = try LibraryJournal.recoverPending(root: root) { books = recovered }
    }
    private func transact(_ operation: Operation) throws {
        guard !frozen else { throw BackupFailure.conflict }
        let journal = root.appendingPathComponent("operations.json")
        guard !manager.fileExists(atPath: journal.path) else { throw DocumentError.unavailable }
        try LibraryJournal.write(LibraryJournal.validated(operation), to: journal)
        try recoverPending()
    }
    func importDocument(_ external: URL, charset: TextCharset) async throws -> Book {
        guard !frozen else { throw BackupFailure.conflict }
        try recoverPending()
        let access = external.startAccessingSecurityScopedResource()
        defer { if access { external.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        let stage = root.appendingPathComponent("Staging").appendingPathComponent(id.uuidString)
        let source = stage.appendingPathComponent("source")
        try manager.createDirectory(at: source, withIntermediateDirectories: true)
        var committed = false
        defer {
            if !committed && !manager.fileExists(atPath: root.appendingPathComponent("operations.json").path) {
                try? manager.removeItem(at: stage)
                try? manager.removeItem(at: covers.appendingPathComponent(id.uuidString + ".jpg"))
            }
        }
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var copyError: Error?
        let name = external.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { throw DocumentError.invalidPath }
        let local = source.appendingPathComponent(name)
        coordinator.coordinate(readingItemAt: external, options: [], error: &coordinationError) { url in
            do {
                try Self.validateImportTree(url)
                try self.manager.copyItem(at: url, to: local)
            } catch { copyError = error }
        }
        if let error = coordinationError { throw error }
        if let error = copyError { throw error }
        try Self.validateImportTree(local)
        let values = try local.resourceValues(forKeys: [.isDirectoryKey])
        let ext = local.pathExtension.lowercased()
        let mediaKind = values.isDirectory == true ? MediaKind.gallery : MediaKind.classify(name)
        var kind: ReaderKind = mediaKind.readerKind ?? .image
        if ext == "epub", let document = try? EPUBParser.parse(ZIPReader(url: local)), !document.hasBodyText { kind = .image }
        let pageSource: ReaderPageSource?
        do { pageSource = mediaKind.readerKind == nil ? nil : try PageSourceFactory.open(url: local, kind: kind, charset: charset) }
        catch DocumentError.encrypted where mediaKind == .pdf { pageSource = nil }
        let fingerprint = try Self.fingerprint(local)
        if let existing = try LibraryJournal.matchingImport(fingerprint: fingerprint, stagingID: id, incomingName: name, books: books, root: root) { return existing }
        var book = Book(id: id, title: external.deletingPathExtension().lastPathComponent, kind: kind, sourceName: name,
                        fingerprint: fingerprint, pageCount: pageSource?.pageCount ?? 0, imported: Date())
        book.charset = charset
        book.mediaKind = mediaKind
        let fileValues = try local.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        book.byteCount = Int64(fileValues.fileSize ?? 0); book.modified = fileValues.contentModificationDate
        if let image = pageSource as? ImagePageSource {
            book.comic = image.comic
            if let title = image.comic?.title { book.title = title }
        }
        if let epub = pageSource as? EPUBPageSource, let title = epub.document.title, !title.isEmpty { book.title = title }
        if let tar = pageSource as? TARPageSource { book.comic = tar.comic }
        book.detectedWideCover = (pageSource?.aspectRatio(page: 0) ?? 0.7) > 1
        try LibraryJournal.write(book, to: stage.appendingPathComponent("metadata.json"))
        // Rendering here is serialized with library operations; no detached mutation of the source.
        if let pageSource = pageSource { try await ThumbnailService(root: covers).create(id: id, source: pageSource) }
        try recoverPending()
        try transact(Operation(kind: .importing, id: id, next: books + [book]))
        committed = true
        return book
    }
    static func validateImportTree(_ url: URL) throws {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        let first = try url.resourceValues(forKeys: keys)
        guard first.isSymbolicLink != true else { throw DocumentError.invalidPath }
        if first.isDirectory != true {
            guard first.isRegularFile == true, (first.fileSize ?? 0) <= 8 * 1024 * 1024 * 1024 else { throw DocumentError.tooLarge }; return
        }
        var count = 0; var total: UInt64 = 0
        var enumerationError: Error?
        guard let files = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, error in enumerationError = error; return false }) else { throw DocumentError.unavailable }
        for case let file as URL in files {
            let values = try file.resourceValues(forKeys: keys)
            guard values.isSymbolicLink != true, values.isDirectory == true || values.isRegularFile == true else { throw DocumentError.invalidPath }
            count += 1; total += UInt64(max(0, values.fileSize ?? 0))
            guard count <= 50_000, total <= 8 * 1024 * 1024 * 1024 else { throw DocumentError.tooLarge }
        }
        if let error = enumerationError { throw error }
    }
    private static func fingerprint(_ url: URL) throws -> String {
        var hash = SHA256()
        let isFolder = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        let files: [URL]
        if isFolder {
            guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) else { throw DocumentError.unavailable }
            var found: [URL] = []
            for case let file as URL in enumerator { if try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true { found.append(file) } }
            files = found.sorted { $0.path < $1.path }
        } else { files = [url] }
        for file in files {
            if isFolder { hash.update(data: Data(file.path.dropFirst(url.path.count).utf8)); hash.update(data: Data([0])) }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty { hash.update(data: chunk) }
            hash.update(data: Data([0xFF]))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    func move(_ id: UUID, toTrash: Bool) throws {
        try recoverPending()
        guard let index = books.firstIndex(where: { $0.id == id }), books[index].trashed != toTrash else { return }
        var next = books; next[index].trashed = toTrash
        try transact(Operation(kind: toTrash ? .trash : .restore, id: id, next: next))
    }
    func delete(_ id: UUID) throws {
        try recoverPending()
        guard books.contains(where: { $0.id == id && $0.trashed }) else { throw DocumentError.unavailable }
        try transact(Operation(kind: .delete, id: id, next: books.filter { $0.id != id }))
        try? manager.removeItem(at: covers.appendingPathComponent(id.uuidString + ".jpg"))
    }
    func saveProgress(id: UUID, progress: ReadingProgress, pageCount: Int, charset: TextCharset) throws {
        guard !frozen else { throw BackupFailure.conflict }
        // Commit recovered state to actor memory before a later progress write
        // can fail. Otherwise a removed journal could leave stale actor state.
        try recoverPending()
        let item = try LegacyLibraryMigration.items(books.filter { $0.id == id }).first
        books = try LibraryJournal.saveProgress(id: id, progress: progress, pageCount: pageCount, charset: charset, books: books, root: root, recordHistory: item.map { authorization.permits($0) && historyPolicy.permits($0) } ?? false)
    }
    func freeze(_ value: Bool) { frozen = value }
    func clearLastRead(_ id: UUID? = nil) throws {
        guard !frozen else { throw BackupFailure.conflict }
        var next = books
        for index in next.indices where id == nil || next[index].id == id { next[index].lastRead = nil }
        try LibraryJournal.writeIndex(next, root: root); books = next
    }
    func reload() throws { books = try MigrationRules.books(root: root) }
    func validateIndex() -> Bool {
        guard let bytes = try? Data(contentsOf: root.appendingPathComponent("library.json")), let decoded = try? JSONDecoder().decode([Book].self, from: bytes) else { return false }
        guard let validated = try? LibraryIndex.validated(decoded) else { return false }
        return validated == books && !manager.fileExists(atPath: root.appendingPathComponent("operations.json").path)
    }
    func storageBytes() -> Int64 {
        guard let iterator = manager.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in iterator { if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true { total += Int64(values.fileSize ?? 0) } }
        return total
    }
    func clearCoverCache() throws {
        let directories = [covers, covers.deletingLastPathComponent().appendingPathComponent("PlaybackArtwork")]
        for directory in directories where manager.fileExists(atPath: directory.path) {
            for url in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where ["jpg", "png"].contains(url.pathExtension.lowercased()) { try manager.removeItem(at: url) }
        }
    }
}
