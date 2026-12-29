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
    static func affectedAssociations(current: BackupPayload, incoming: BackupPayload, mode: RestoreMode) -> Int {
        let selected = incoming.selection
        guard selected.library && selected.sources || selected.history && selected.sources else { return 0 }
        func count<T, ID: Hashable>(_ old: [T], _ new: [T], id: (T) -> ID) -> Int {
            if mode == .replace { return old.count }
            let ids = Set(new.map(id)); return old.filter { ids.contains(id($0)) }.count
        }
        var total = 0
        if selected.library && selected.sources {
            total += count(current.networkLinks, incoming.networkLinks, id: { $0.id })
            total += count(current.catalog.externalItems, incoming.catalog.externalItems, id: { $0.id })
        }
        if selected.history && selected.sources {
            total += count(current.remotePlayback, incoming.remotePlayback, id: { ResourceID(sourceID: $0.sourceID, objectID: $0.id) })
        }
        return total
    }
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
            if selected.sources { result.networkLinks = replace ? incoming.networkLinks : merged(current.networkLinks, incoming.networkLinks, id: { $0.id }) }
        }
        if selected.sources {
            result.networkSources = replace ? incoming.networkSources : merged(current.networkSources, incoming.networkSources, id: { $0.id })
            // Reuse an existing local grant only when its UUID already belongs to this device.
            let sources = incoming.catalog.sources.map { source in current.catalog.sources.first(where: { $0.id == source.id }) ?? source }
            result.catalog.sources = replace ? sources : merged(current.catalog.sources, sources, id: { $0.id })
            if !selected.history {
                let historySources = Set(current.remotePlayback.map(\.sourceID))
                result.networkSources = merged(current.networkSources.filter { historySources.contains($0.id) }, result.networkSources, id: { $0.id })
            }
            if !selected.library {
                // Unselected library associations retain the source definitions
                // that make them usable, even during sources-only replacement.
                var networkIDs = Set(current.networkLinks.map { $0.id.sourceID })
                if !selected.history { networkIDs.formUnion(current.remotePlayback.map(\.sourceID)) }
                let localIDs = Set(current.catalog.externalItems.map { $0.id.sourceID })
                result.networkSources = merged(current.networkSources.filter { networkIDs.contains($0.id) }, result.networkSources, id: { $0.id })
                result.catalog.sources = merged(current.catalog.sources.filter { localIDs.contains($0.id) }, result.catalog.sources, id: { $0.id })
            }
            if selected.library { result.catalog.externalItems = replace ? incoming.catalog.externalItems : merged(current.catalog.externalItems, incoming.catalog.externalItems, id: { $0.id }) }
        }
        if selected.history {
            if selected.sources { result.remotePlayback = replace ? incoming.remotePlayback : merged(current.remotePlayback, incoming.remotePlayback, id: { ResourceID(sourceID: $0.sourceID, objectID: $0.id) }) }
            result.catalog.history = replace ? incoming.catalog.history : merged(current.catalog.history, incoming.catalog.history, id: { $0.id })
            result.catalog.history.sort { $0.date > $1.date }; result.catalog.history = Array(result.catalog.history.prefix(50_000))
            result.catalog.searches = replace ? incoming.catalog.searches : Array(NSOrderedSet(array: incoming.catalog.searches + current.catalog.searches).array.compactMap { $0 as? String }.prefix(50))
            let dates = Dictionary(uniqueKeysWithValues: incoming.catalog.history.map { ($0.id, $0.date) })
            for index in result.books.indices {
                if let date = dates[.imported(result.books[index].id)] { result.books[index].lastRead = date }
                else if replace { result.books[index].lastRead = nil }
            }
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
        if selected.music {
            result.playlists = replace ? incoming.playlists : merged(current.playlists, incoming.playlists, id: { $0.id })
            if replace { result.queue = incoming.queue }
            else {
                let entries = merged(current.queue.entries, incoming.queue.entries, id: { $0.id })
                guard entries.count <= 20_000 else { throw BackupFailure.tooLarge }
                result.queue.replace(entries, start: current.queue.currentID ?? incoming.queue.currentID)
            }
        }
        if selected.credentials { result.credentials = merged(current.credentials, incoming.credentials, id: { $0.sourceID }) }
        // Embedded copies obey the same progress/history authorization as books.
        func retained(_ item: MediaItem, old: MediaItem?) -> MediaItem {
            var item = item
            if var book = item.book, let old = old?.book ?? oldBooks[book.id] {
                if !selected.progress { book.progress = old.progress; book.pageCount = old.pageCount }
                if !selected.history { book.lastRead = old.lastRead }
                item.book = book
            }
            return item
        }
        if selected.library && selected.sources {
            let external = Dictionary(uniqueKeysWithValues: current.catalog.externalItems.map { ($0.id, $0) })
            let links = Dictionary(uniqueKeysWithValues: current.networkLinks.map { ($0.id, $0) })
            result.catalog.externalItems = result.catalog.externalItems.map { retained($0, old: external[$0.id]) }
            result.networkLinks = result.networkLinks.map { retained($0, old: links[$0.id]) }
        }
        if selected.music {
            let queue = Dictionary(uniqueKeysWithValues: current.queue.entries.map { ($0.id, $0.item) })
            result.queue.mapEntries { var entry = $0; entry.item = retained(entry.item, old: queue[entry.id]); return entry }
            let lists = Dictionary(uniqueKeysWithValues: current.playlists.map { ($0.id, $0) })
            result.playlists = result.playlists.map { list in
                var list = list
                let entries = Dictionary(uniqueKeysWithValues: (lists[list.id]?.entries ?? []).map { ($0.id, $0.item) })
                list.entries = list.entries.map { var entry = $0; entry.item = retained(entry.item, old: entries[entry.id]); return entry }
                return list
            }
        }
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
