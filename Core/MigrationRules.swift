import Foundation

enum MigrationRules {
    static let marker = "stage1-to-m4-v1.done"
    static func preferences(_ defaults: UserDefaults) {
        if defaults.object(forKey: "reader_double_tap_action") == nil, defaults.bool(forKey: "pref_double_tap_to_zoom") {
            defaults.set(1, forKey: "reader_double_tap_action")
        }
    }
    // Read both Stage 1 indexes before changing either. Invalid input leaves every
    // original byte intact; legacy files are retained alongside the new catalog.
    static func books(root: URL) throws -> [Book] {
        let library = root.appendingPathComponent("library.json"), progress = root.appendingPathComponent("progress.json")
        var books = FileManager.default.fileExists(atPath: library.path) ? try JSONDecoder().decode([Book].self, from: BackupArchive.read(library)) : []
        guard try LibraryIndex.validated(books) == books else { throw DocumentError.corrupt }
        if FileManager.default.fileExists(atPath: progress.path) {
            let saved = try JSONDecoder().decode([String: ReadingProgress].self, from: BackupArchive.read(progress))
            for (id, position) in saved { guard UUID(uuidString: id) != nil else { throw DocumentError.corrupt }; try BackupValidation.progress(position) }
            // Stage 1 wrote library first, detached progress second. A newer
            // library means the second write was interrupted; retain its position.
            let libraryDate = try library.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast
            let progressDate = try progress.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast
            for index in books.indices {
                if progressDate >= libraryDate, let position = saved[books[index].id.uuidString] { books[index].progress = position }
            }
        }
        try BackupValidation.books(books)
        return books
    }
    static func catalog(_ old: CatalogSnapshot, books: [Book], includeHistory: Bool) throws -> CatalogSnapshot {
        var next = old
        let progressIDs = Set(next.progress.map(\.id)), historyIDs = Set(next.history.map(\.id))
        let items = try LegacyLibraryMigration.items(books)
        next.progress += books.filter { !progressIDs.contains(.imported($0.id)) }.map { CatalogProgress(id: .imported($0.id), progress: MediaProgress(reading: $0.progress, pageCount: $0.pageCount)) }
        if includeHistory {
            for item in items where next.historyPolicy.permits(item) && !historyIDs.contains(item.id) {
                if let date = item.book?.lastRead { next.history.append(HistoryEntry(id: item.id, date: date, directory: false)) }
            }
            next.history.sort { $0.date > $1.date }; next.history = Array(next.history.prefix(50_000))
        }
        return try next.validated()
    }
    static func run(root: URL, catalog: CatalogSnapshot, books: [Book]) throws -> CatalogSnapshot {
        let done = root.appendingPathComponent(marker), fm = FileManager.default
        guard !fm.fileExists(atPath: done.path) else { return catalog }
        // Preserve the already-shipped M1 "history cleared" marker.
        let includeHistory = !fm.fileExists(atPath: root.appendingPathComponent("media-migration-v1.done").path)
        let next = try self.catalog(catalog, books: books, includeHistory: includeHistory)
        try preserveOriginals(root: root)
        try LibraryJournal.write(next, to: root.appendingPathComponent("media-index-v1.json"))
        try Data("1".utf8).write(to: done, options: .atomic)
        return next
    }
    static func preserveOriginals(root: URL) throws {
        let fm = FileManager.default
        for name in ["library.json", "progress.json"] {
            let source = root.appendingPathComponent(name), copy = root.appendingPathComponent("stage1-original-" + name)
            if fm.fileExists(atPath: source.path), !fm.fileExists(atPath: copy.path) { try fm.copyItem(at: source, to: copy) }
        }
    }
}
