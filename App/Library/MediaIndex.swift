import Foundation

actor MediaIndex {
    private let url: URL
    private var state: CatalogSnapshot
    init(root: URL) throws {
        url = root.appendingPathComponent("media-index-v1.json")
        if FileManager.default.fileExists(atPath: url.path) {
            let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
            guard try handle.seekToEnd() <= 256 * 1024 * 1024 else { throw DocumentError.tooLarge }
            try handle.seek(toOffset: 0)
            state = try JSONDecoder().decode(CatalogSnapshot.self, from: handle.readToEnd() ?? Data()).validated()
        } else { state = CatalogSnapshot() }
    }
    func snapshot() -> CatalogSnapshot { state }
    private func update(_ mutation: (inout CatalogSnapshot) throws -> Void) throws {
        var next = state
        try mutation(&next)
        next = try next.validated()
        try LibraryJournal.write(next, to: url)
        state = next
    }
    func setSource(_ source: LocalSource, items: [MediaItem]?) throws {
        let previous = Dictionary(uniqueKeysWithValues: state.externalItems.map { ($0.id, $0) })
        let changed = (items ?? []).filter { item in previous[item.id].map { $0.size != item.size || $0.modified != item.modified } ?? false }.compactMap { $0.book?.id }
        try update { next in
            next.sources.removeAll { $0.id == source.id }; next.sources.append(source)
            if let items = items { next.externalItems.removeAll { $0.id.sourceID == source.id }; next.externalItems += items }
        }
        if let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            for id in changed { try? FileManager.default.removeItem(at: cache.appendingPathComponent("Covers").appendingPathComponent(id.uuidString + ".jpg")) }
        }
    }
    func removeSource(_ id: UUID) throws {
        try update { next in
            next.sources.removeAll { $0.id == id }; next.externalItems.removeAll { $0.id.sourceID == id }
            next.favorites.removeAll { $0.sourceID == id }; next.history.removeAll { $0.id.sourceID == id }; next.progress.removeAll { $0.id.sourceID == id }
        }
    }
    func favorite(_ ids: [ResourceID], value: Bool) throws {
        try update { next in
            let selection = Set(ids); next.favorites.removeAll { selection.contains($0) }
            if value { next.favorites += Array(selection).sorted { $0.objectID < $1.objectID } }
        }
    }
    func record(_ item: MediaItem) throws {
        guard state.historyPolicy.permits(item) else { return }
        try update { next in
            next.history.removeAll { $0.id == item.id }
            next.history.insert(HistoryEntry(id: item.id, date: Date(), directory: item.kind == .directory), at: 0)
            next.history = Array(next.history.prefix(50_000))
        }
    }
    func clearHistory(id: ResourceID? = nil) throws { try update { next in if let id = id { next.history.removeAll { $0.id == id } } else { next.history = [] } } }
    func setPolicy(_ policy: HistoryPolicy) throws { try update { $0.historyPolicy = policy } }
    func search(_ query: String) throws { try update { $0.searches = SearchRules.remember(query, in: $0.searches, enabled: $0.historyPolicy.enabled && $0.historyPolicy.recordSearches) } }
    func clearSearches() throws { try update { $0.searches = [] } }
    func setFolder(_ key: String, preferences: FolderPreferences) throws { try update { $0.folders[key] = preferences } }
    func resetFolders() throws { try update { $0.folders = [:] } }
    func saveProgress(_ id: ResourceID, progress: MediaProgress) throws {
        try update { next in next.progress.removeAll { $0.id == id }; next.progress.append(CatalogProgress(id: id, progress: progress)) }
    }
    func savePlayback(_ item: MediaItem, progress: MediaProgress) throws {
        let current = state.externalItems.first { $0.id == item.id } ?? item
        guard PlaybackPrivacy.permits(current, policy: state.historyPolicy) else { return }
        try update { next in
            next.progress.removeAll { $0.id == item.id }; next.progress.append(CatalogProgress(id: item.id, progress: progress))
            next.history.removeAll { $0.id == item.id }; next.history.insert(HistoryEntry(id: item.id, date: Date(), directory: false), at: 0)
            next.history = Array(next.history.prefix(50_000))
        }
    }
    func migrateHistory(_ books: [Book]) throws {
        // Idempotent merge. Do not resurrect history after a user clears it.
        let marker = url.deletingLastPathComponent().appendingPathComponent("media-migration-v1.done")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        try update { next in
            if next.historyPolicy.enabled {
                let existing = Set(next.history.map(\.id))
                next.history += books.compactMap { book in
                    guard let date = book.lastRead, !book.trashed, !existing.contains(.imported(book.id)) else { return nil }
                    return HistoryEntry(id: .imported(book.id), date: date, directory: false)
                }
                next.history.sort { $0.date > $1.date }
            }
        }
        try Data("1".utf8).write(to: marker, options: .atomic)
    }
}
