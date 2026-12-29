import Foundation

actor MediaIndex {
    private let url: URL
    private var state: CatalogSnapshot
    private var frozen = false
    private struct GallerySession {
        let item: MediaItem
        let authorizationGeneration: Int
        var sequence: Int
    }
    private var galleries: [UUID: GallerySession] = [:]
    func beginGallery(_ item: MediaItem) throws -> UUID? {
        _ = try GalleryRules.parse(item.id, kind: item.sourceKind)
        guard !frozen, authorization.permits(item), state.historyPolicy.permits(item) else { return nil }
        if item.sourceKind == .files { guard state.sources.contains(where: { $0.id == item.id.sourceID && $0.availability == .available }) else { return nil } }
        let token = UUID()
        galleries[token] = GallerySession(item: item, authorizationGeneration: authorization.generation, sequence: 0)
        return token
    }
    func invalidateGalleries(source: UUID? = nil) {
        if let source = source { galleries = galleries.filter { $0.value.item.id.sourceID != source } }
        else { galleries = [:] }
    }
    func endGallery(_ token: UUID) { galleries.removeValue(forKey: token) }
    func commitGallery(_ token: UUID, sequence: Int, progress: ReadingProgress, count: Int) throws {
        guard var session = galleries[token], sequence > session.sequence,
              authorization.permits(session.item, generation: session.authorizationGeneration),
              state.historyPolicy.permits(session.item), !frozen else { return }
        if session.item.sourceKind == .files {
            guard state.sources.contains(where: { $0.id == session.item.id.sourceID && $0.availability == .available }) else { return }
        }
        guard count > 0, count <= Int(Int32.max), progress.realPage < count else { throw BackupFailure.invalid }
        try BackupValidation.progress(progress)
        let item = session.item
        try update { next in
            next.progress.removeAll { $0.id == item.id }
            next.progress.append(CatalogProgress(id: item.id, progress: MediaProgress(reading: progress, pageCount: count)))
            next.history.removeAll { $0.id == item.id }
            next.history.insert(HistoryEntry(id: item.id, date: Date(), directory: false), at: 0)
            next.history = Array(next.history.prefix(50_000))
        }
        session.sequence = sequence; galleries[token] = session
    }
    let authorization: HistoryAuthorization
    init(root: URL, authorization: HistoryAuthorization) throws {
        self.authorization = authorization
        url = root.appendingPathComponent("media-index-v1.json")
        if FileManager.default.fileExists(atPath: url.path) {
            let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
            guard try handle.seekToEnd() <= 256 * 1024 * 1024 else { throw DocumentError.tooLarge }
            try handle.seek(toOffset: 0)
            state = try JSONDecoder().decode(CatalogSnapshot.self, from: handle.readToEnd() ?? Data()).validated()
        } else { state = CatalogSnapshot() }
        authorization.set(state.historyPolicy)
        PrivacyAuthorization.shared.set(state.privacyPolicy)
    }
    func snapshot() -> CatalogSnapshot { state }
    private func update(_ mutation: (inout CatalogSnapshot) throws -> Void) throws {
        guard !frozen else { throw BackupFailure.conflict }
        var next = state
        try mutation(&next)
        next = try next.validated()
        try LibraryJournal.write(next, to: url)
        state = next
    }
    func setSource(_ source: LocalSource, items: [MediaItem]?) throws {
        if let old = state.sources.first(where: { $0.id == source.id }), old.bookmark != source.bookmark || old.availability != source.availability { invalidateGalleries(source: source.id) }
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
        invalidateGalleries(source: id)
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
        guard authorization.permits(item), state.historyPolicy.permits(item) else { return }
        try update { next in
            next.history.removeAll { $0.id == item.id }
            next.history.insert(HistoryEntry(id: item.id, date: Date(), directory: item.kind == .directory), at: 0)
            next.history = Array(next.history.prefix(50_000))
        }
    }
    func clearHistory(id: ResourceID? = nil) throws { invalidateGalleries(); try update { next in if let id = id { next.history.removeAll { $0.id == id } } else { next.history = [] } } }
    func setPolicy(_ policy: HistoryPolicy) throws { try update { $0.historyPolicy = policy }; authorization.set(policy) }
    func setPrivacy(_ policy: PrivacyPolicy) throws { try update { $0.privacy = policy } }
    func search(_ query: String) throws { try update { $0.searches = SearchRules.remember(query, in: $0.searches, enabled: authorization.permitsSearch() && $0.historyPolicy.enabled && $0.historyPolicy.recordSearches) } }
    func clearSearches() throws { try update { $0.searches = [] } }
    func setFolder(_ key: String, preferences: FolderPreferences) throws { try update { $0.folders[key] = preferences } }
    func resetFolders() throws { try update { $0.folders = [:] } }
    func saveProgress(_ id: ResourceID, progress: MediaProgress) throws {
        guard !id.objectID.hasPrefix("gallery:") else { throw BackupFailure.invalid }
        try update { next in next.progress.removeAll { $0.id == id }; next.progress.append(CatalogProgress(id: id, progress: progress)) }
    }
    func savePlayback(_ item: MediaItem, progress: MediaProgress) throws {
        let current = state.externalItems.first { $0.id == item.id } ?? item
        guard authorization.permits(current), PlaybackPrivacy.permits(current, policy: state.historyPolicy) else { return }
        try update { next in
            next.progress.removeAll { $0.id == item.id }; next.progress.append(CatalogProgress(id: item.id, progress: progress))
            next.history.removeAll { $0.id == item.id }; next.history.insert(HistoryEntry(id: item.id, date: Date(), directory: false), at: 0)
            next.history = Array(next.history.prefix(50_000))
        }
    }
    func migrateHistory(_ books: [Book]) throws {
        state = try MigrationRules.run(root: url.deletingLastPathComponent(), catalog: state, books: books)
    }
    func freeze(_ value: Bool) { frozen = value; if value { invalidateGalleries() } }
    func reload() throws {
        invalidateGalleries()
        state = try JSONDecoder().decode(CatalogSnapshot.self, from: BackupArchive.read(url)).validated()
        authorization.set(state.historyPolicy); PrivacyAuthorization.shared.set(state.privacyPolicy)
    }
}
