import Foundation

enum RestoreMode: String, CaseIterable, Codable { case merge, replace }
struct RestoreSummary {
    let books: Int, histories: Int, sources: Int, playlists: Int, favorites: Int, progress: Int, credentials: Int
    init(_ value: BackupPayload) {
        books = value.books.count; histories = value.catalog.history.count
        sources = value.catalog.sources.count + value.networkSources.count
        playlists = value.playlists.count; favorites = value.catalog.favorites.count
        progress = value.catalog.progress.count; credentials = value.credentials.count
    }
    static func missingMedia(_ books: [Book], root: URL) -> Int {
        books.filter { book in
            let url = root.appendingPathComponent(book.trashed ? "Trash" : "Library").appendingPathComponent(book.id.uuidString).appendingPathComponent("source").appendingPathComponent(book.sourceName)
            return !FileManager.default.fileExists(atPath: url.path)
        }.count
    }
}
enum RestorePlan {
    static func merged<T, ID: Hashable>(_ old: [T], _ new: [T], id: (T) -> ID) -> [T] {
        let incoming = Set(new.map(id)); return old.filter { !incoming.contains(id($0)) } + new
    }
    static func make(current: BackupPayload, incoming: BackupPayload, mode: RestoreMode) throws -> BackupPayload {
        try BackupValidation.validate(incoming, encrypted: true)
        try BackupValidation.books(current.books)
        let oldBooks = Dictionary(uniqueKeysWithValues: current.books.map { ($0.id, $0) })
        var result = current
        let selected = incoming.selection, replace = mode == .replace
        if selected.settings {
            result.preferences = replace ? incoming.preferences : current.preferences.merging(incoming.preferences) { _, new in new }
            result.catalog.historyPolicy = incoming.catalog.historyPolicy; result.catalog.privacy = incoming.catalog.privacy
        }
        if selected.library {
            for book in incoming.books {
                if let old = oldBooks[book.id], old.fingerprint != book.fingerprint { throw BackupFailure.conflict }
            }
            var books = incoming.books
            for index in books.indices {
                // Restoring metadata must never move/delete a physical book or recycle-bin file.
                if let old = oldBooks[books[index].id] {
                    books[index].trashed = old.trashed
                    books[index].sourceName = old.sourceName; books[index].kind = old.kind; books[index].mediaKind = old.mediaKind
                    if !selected.progress { books[index].progress = old.progress; books[index].pageCount = old.pageCount }
                    if !selected.history { books[index].lastRead = old.lastRead }
                }
            }
            result.books = replace ? books : merged(current.books, books, id: { $0.id })
            result.catalog.folders = replace ? incoming.catalog.folders : current.catalog.folders.merging(incoming.catalog.folders) { _, new in new }
            result.networkLinks = replace ? incoming.networkLinks : merged(current.networkLinks, incoming.networkLinks, id: { $0.id })
        }
        if selected.sources {
            result.networkSources = replace ? incoming.networkSources : merged(current.networkSources, incoming.networkSources, id: { $0.id })
            // Reuse an existing local grant only when its UUID already belongs to this device.
            let sources = incoming.catalog.sources.map { source in current.catalog.sources.first(where: { $0.id == source.id }) ?? source }
            result.catalog.sources = replace ? sources : merged(current.catalog.sources, sources, id: { $0.id })
            result.catalog.externalItems = replace ? incoming.catalog.externalItems : merged(current.catalog.externalItems, incoming.catalog.externalItems, id: { $0.id })
            result.remotePlayback = replace ? incoming.remotePlayback : merged(current.remotePlayback, incoming.remotePlayback, id: { ResourceID(sourceID: $0.sourceID, objectID: $0.id) })
        }
        if selected.history {
            result.catalog.history = replace ? incoming.catalog.history : merged(current.catalog.history, incoming.catalog.history, id: { $0.id })
            result.catalog.history.sort { $0.date > $1.date }; result.catalog.history = Array(result.catalog.history.prefix(50_000))
            result.catalog.searches = replace ? incoming.catalog.searches : Array(NSOrderedSet(array: incoming.catalog.searches + current.catalog.searches).array.compactMap { $0 as? String }.prefix(50))
        }
        if selected.progress {
            result.catalog.progress = replace ? incoming.catalog.progress : merged(current.catalog.progress, incoming.catalog.progress, id: { $0.id })
            result.readerModeProgress = replace ? incoming.readerModeProgress : current.readerModeProgress.merging(incoming.readerModeProgress) { _, new in new }
            let positions = Dictionary(uniqueKeysWithValues: incoming.catalog.progress.map { ($0.id, $0.progress) })
            for i in result.books.indices {
                if let position = positions[.imported(result.books[i].id)] { result.books[i].progress = position.reading; result.books[i].pageCount = position.pageCount }
                else if replace, !selected.library { result.books[i].progress = ReadingProgress() }
            }
        }
        if selected.favorites { result.catalog.favorites = replace ? incoming.catalog.favorites : merged(current.catalog.favorites, incoming.catalog.favorites, id: { $0 }) }
        if selected.music { result.playlists = replace ? incoming.playlists : merged(current.playlists, incoming.playlists, id: { $0.id }); result.queue = incoming.queue }
        if selected.credentials { result.credentials = merged(current.credentials, incoming.credentials, id: { $0.sourceID }) }
        let networkIDs = Set(result.networkSources.map(\.id)), localIDs = Set(result.catalog.sources.map(\.id))
        result.networkLinks.removeAll { !networkIDs.contains($0.id.sourceID) }
        result.remotePlayback.removeAll { !networkIDs.contains($0.sourceID) }
        result.catalog.externalItems.removeAll { !localIDs.contains($0.id.sourceID) }
        result.credentials.removeAll { !networkIDs.contains($0.sourceID) }
        result.selection = BackupSelection(); result.selection.history = true; result.selection.credentials = true
        // Validate the portable projection; actual device-bound bookmarks remain local.
        try BackupValidation.validate(result.selected(result.selection), encrypted: true)
        return result
    }
}
