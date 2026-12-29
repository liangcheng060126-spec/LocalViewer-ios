import Foundation
import Combine

struct ReaderPresentation: Identifiable {
    var id: ResourceID { item.id }
    let item: MediaItem
    let book: Book
    let input: ReaderInput
    var galleryCommit: ((ReadingProgress, Int, Int) async -> Void)?
    var galleryEnd: (() async -> Void)?
    var historyPermitted: () -> Bool = { true }
    init(item: MediaItem, book: Book, url: URL, lease: FilesLease?) {
        self.item = item; self.book = book; input = .document(url, lease)
    }
    init(item: MediaItem, book: Book, input: ReaderInput) { self.item = item; self.book = book; self.input = input }
}
@MainActor final class AppModel: ObservableObject {
    @Published private(set) var books: [Book] = []
    @Published private(set) var catalog = CatalogSnapshot()
    @Published private(set) var busy = false
    @Published var errorKey: String?
    @Published var selectedReader: ReaderPresentation?
    var pendingReaderID: ResourceID?
    @Published var preview: PreviewPresentation?
    @Published var importing = false
    @Published var importFolder = false
    @Published var authorizing = false
    @Published var selectingPhotos = false
    @Published var selectingBackup = false
    @Published var backupSettings = false
    var authorizingLibraryRole = true
    var importingAudioOnly = false
    let dialogs = LVDialogHost()
    var replacingSource: UUID?
    let preferences: ReaderPreferences
    let diagnostics: DiagnosticsService
    let theme: ThemeStore
    let router: AppRouter
    let filesAccess: FilesAccess
    let network: NetworkWorkspace
    let playback: PlaybackCoordinator
    let historyAuthorization: HistoryAuthorization
    @Published var incomingBackup: URL?
    private(set) var store: LibraryStore?
    private(set) var index: MediaIndex?
    private var preferenceObservation: AnyCancellable?
    init() {
        let authorization = HistoryAuthorization(); historyAuthorization = authorization
        let recovered = RestoreService.recoverAtLaunch()
        preferences = ReaderPreferences(allowWrites: recovered); diagnostics = DiagnosticsService(); theme = ThemeStore()
        // Load privacy authorization synchronously before creating any automatic
        // navigation or playback persistence. MediaIndex refreshes it below too.
        if let root = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true),
           let bytes = try? BackupArchive.read(root.appendingPathComponent("media-index-v1.json")),
           let catalog = try? JSONDecoder().decode(CatalogSnapshot.self, from: bytes) {
            authorization.set(catalog.historyPolicy); PrivacyAuthorization.shared.set(catalog.privacyPolicy)
        }
        router = AppRouter(authorization: authorization); filesAccess = FilesAccess(); network = NetworkWorkspace(); playback = PlaybackCoordinator()
        guard recovered else { errorKey = "backup_recovery_required"; busy = true; return }
        network.model = self
        playback.connect(self)
        preferenceObservation = preferences.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        do {
            let library = try LibraryStore(authorization: historyAuthorization); store = library
            index = try MediaIndex(root: library.root, authorization: historyAuthorization)
        } catch { errorKey = "error_library" }
        Task {
            if let store = store, let index = index { do { try await index.migrateHistory(await store.snapshot()) } catch { errorKey = "error_library" } }
            await refresh()
            do {
                if catalog.privacyPolicy.clearHistoryOnLaunch { try await index?.clearHistory(); try await store?.clearLastRead() }
                if catalog.privacyPolicy.clearSearchOnLaunch || catalog.privacyPolicy.clearHistoryOnLaunch { try await index?.clearSearches() }
            } catch { errorKey = "error_save" }
            await refresh(); await scanSources()
        }
    }
    var media: [MediaItem] {
        var result = (try? LegacyLibraryMigration.items(books)) ?? []
        result += catalog.externalItems
        let activeBooks = Set(books.filter { !$0.trashed }.map(\.id))
        result += network.items.filter { $0.book.map { activeBooks.contains($0.id) } == true }
        var indexedIDs = Set(result.map(\.id))
        result += network.playbackItems.filter { indexedIDs.insert($0.id).inserted }
        let saved = Dictionary(uniqueKeysWithValues: catalog.progress.map { ($0.id, $0.progress) })
        return result.map { value in
            var item = value
            if let progress = saved[item.id], item.sourceKind != .imported { item.book?.progress = progress.reading; item.book?.pageCount = progress.pageCount }
            return item
        }
    }
    var favorites: Set<ResourceID> { Set(catalog.favorites) }
    func refresh() async {
        if let store = store { books = await store.snapshot() }
        if let index = index { catalog = await index.snapshot(); await store?.setHistoryPolicy(catalog.historyPolicy) }
    }
    func execute(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }; busy = true
        Task {
            defer { busy = false }
            do { try await operation() } catch { errorKey = ReaderSession.message(error) }
            await refresh()
        }
    }
    func importURLs(_ urls: [URL]) {
        guard let store = store else { return }
        let charset = TextCharset(rawValue: preferences.integer("pref_ebook_charset")) ?? .automatic
        execute { for url in urls { _ = try await store.importDocument(url, charset: charset) } }
    }
    func importPhotoCopies(_ urls: [URL]) {
        guard let store = store, !busy else { urls.forEach { try? FileManager.default.removeItem(at: $0) }; return }
        let charset = TextCharset(rawValue: preferences.integer("pref_ebook_charset")) ?? .automatic
        execute {
            defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }
            for url in urls { _ = try await store.importDocument(url, charset: charset) }
        }
    }
    func authorize(_ urls: [URL]) {
        let replacement = replacingSource; replacingSource = nil
        let role = replacement.flatMap { id in catalog.sources.first { $0.id == id }?.libraryRole } ?? authorizingLibraryRole
        guard let index = index else { return }
        execute {
            for url in urls {
                let source = try await self.filesAccess.authorize(url, replacing: replacement, libraryRole: role)
                try await index.setSource(source, items: nil)
                let (updated, items) = try await self.filesAccess.scan(source)
                try await index.setSource(updated, items: items)
            }
        }
    }
    func scanSources() async {
        guard !busy, let index = index else { return }; busy = true
        defer { busy = false }
        for source in catalog.sources {
            do { let (updated, items) = try await filesAccess.scan(source); try await index.setSource(updated, items: items) }
            catch {
                var failed = source
                let cocoa = error as NSError
                if case FilesAccessFailure.stale = error { failed.availability = .stale }
                else { failed.availability = cocoa.domain == NSCocoaErrorDomain && cocoa.code == NSFileReadNoPermissionError ? .revoked : .offline }
                do { try await index.setSource(failed, items: nil) } catch { errorKey = "error_library" }
            }
        }
        await refresh()
    }
    func resolve(_ item: MediaItem) async throws -> (URL, FilesLease?) {
        if item.sourceKind != .files, item.sourceKind != .imported, let book = item.book, let store = store {
            guard let current = books.first(where: { $0.id == book.id }), !current.trashed else { throw DocumentError.unavailable }
            return (await store.sourceURL(current), nil)
        }
        if item.sourceKind == .imported, let book = item.book, let store = store {
            guard let current = books.first(where: { $0.id == book.id }), !current.trashed else { throw DocumentError.unavailable }
            return (await store.sourceURL(current), nil)
        }
        guard let source = catalog.sources.first(where: { $0.id == item.id.sourceID }) else { throw DocumentError.unavailable }
        let resolved = try await filesAccess.lease(source)
        if resolved.source != source { try await index?.setSource(resolved.source, items: nil) }
        return (try resolved.lease.resolve(item.location.relativePath), resolved.lease)
    }
    func open(_ item: MediaItem) {
        guard !busy, !item.trashed else { return }
        if [.video, .audio, .playlist].contains(item.kind) { playback.open(item); return }
        if item.id.objectID.hasPrefix("gallery:v1:") { reopenGallery(item); return }
        if item.sourceKind == .files, item.kind == .image, item.location.archiveMember == nil {
            execute { try await self.openFilesGallery(source: item.id.sourceID, directory: item.parent, selectedID: item.id.objectID) }; return
        }
        if item.sourceKind == .files, item.kind == .gallery, item.location.archiveMember == nil {
            let prefix = item.location.relativePath + "/"
            let all = media.filter { $0.id.sourceID == item.id.sourceID && $0.kind == .image && !$0.hidden && !$0.trashed && $0.location.archiveMember == nil && $0.location.relativePath.hasPrefix(prefix) }
            let direct = all.filter { $0.parent == item.location.relativePath }
            if !direct.isEmpty, direct.count == all.count {
                execute { try await self.openFilesGallery(source: item.id.sourceID, directory: item.location.relativePath, selectedID: nil, legacy: item.book?.progress) }; return
            }
        }
        execute {
            let (url, lease) = try await self.resolve(item)
            try await self.index?.record(item)
            let book = item.book ?? Book(id: UUID(), title: item.title, kind: .image, sourceName: url.lastPathComponent, fingerprint: item.id.objectID, pageCount: 0, imported: item.modified)
            let presentation = ReaderPresentation(item: item, book: book, url: url, lease: lease)
            if item.kind.readerKind != nil { self.selectedReader = presentation } else { self.preview = PreviewPresentation(id: item.id, url: url, lease: lease) }
        }
    }
    func galleryHistoryItem(_ id: ResourceID) -> MediaItem? {
        guard let key = try? GalleryRules.parse(id) else { return nil }
        let title: String
        if key.kind == .files {
            guard let source = catalog.sources.first(where: { $0.id == id.sourceID }) else { return nil }
            title = key.directory.isEmpty ? source.name : (key.directory as NSString).lastPathComponent
        } else {
            guard let source = network.sources.first(where: { $0.id == id.sourceID && $0.kind == key.kind }) else { return nil }
            title = key.directory.isEmpty ? source.name : (key.directory as NSString).lastPathComponent
        }
        return MediaItem(location: ResourceLocation(resource: id, relativePath: key.directory), title: title, kind: .gallery, sourceKind: key.kind, size: 0, modified: .distantPast, capabilities: [.read])
    }
    private func reopenGallery(_ item: MediaItem) {
        guard let key = try? GalleryRules.parse(item.id, kind: item.sourceKind) else { errorKey = "error_document"; return }
        execute {
            if key.kind == .files { try await self.openFilesGallery(source: item.id.sourceID, directory: key.directory, selectedID: nil) }
            else {
                guard let source = self.network.sources.first(where: { $0.id == item.id.sourceID && $0.kind == key.kind }) else { throw NetworkFailure.notFound }
                let provider = try self.network.provider(source.id), epoch = await RemoteGalleryLoader.shared.epoch(source.id)
                let path = key.kind == .plex ? "/" + key.directory : key.directory
                let first = try await provider.list(path, query: "", sort: .name)
                let listing = try await RemoteGalleryCatalog.complete(first, provider: provider)
                try await self.openRemoteGallery(entries: listing.entries, source: source, provider: provider, container: path, selectedID: nil, order: .sorted(.name, descending: false), epoch: epoch)
            }
        }
    }
    private func galleryPresentation(id: ResourceID, title: String, kind: SourceKind, input: ReaderInput, persistent: Bool) async throws {
        guard let plan = input.plan else { throw DocumentError.empty }
        var book = Book(id: ReaderInput.bookID(id), title: title, kind: .image, sourceName: TransferRules.safeFilename(title, fallback: "Gallery"), fingerprint: "gallery", pageCount: plan.pages.count, imported: Date())
        book.mediaKind = .gallery; book.progress = ReadingProgress(realPage: plan.startIndex, pageFraction: plan.fraction)
        let item = MediaItem(location: ResourceLocation(resource: id, relativePath: ""), title: title, kind: .gallery, sourceKind: kind, size: 0, modified: Date(), capabilities: [.read], book: book)
        var presentation = ReaderPresentation(item: item, book: book, input: input)
        if persistent, let index = index, let token = try await index.beginGallery(item) {
            let authGeneration = historyAuthorization.generation
            presentation.historyPermitted = { [weak self] in self?.historyAuthorization.permits(item, generation: authGeneration) == true }
            presentation.galleryCommit = { [weak self] progress, count, sequence in
                guard let self = self else { return }
                if kind != .files { guard self.network.sources.contains(where: { $0.id == id.sourceID && $0.kind == kind }) else { return } }
                do { try await index.commitGallery(token, sequence: sequence, progress: progress, count: count); self.catalog = await index.snapshot() }
                catch { self.errorKey = "error_save" }
            }
            presentation.galleryEnd = { await index.endGallery(token) }
        } else { presentation.historyPermitted = { false } }
        if Task.isCancelled { await presentation.galleryEnd?(); throw CancellationError() }
        if case .remoteGallery(_, _, let provider, let revision, let epoch, _, _) = input {
            let current = await provider.source
            guard network.sources.contains(where: { $0.id == id.sourceID && $0.revision == revision && $0.kind == current.kind }), await RemoteGalleryLoader.shared.epoch(id.sourceID) == epoch else {
                await presentation.galleryEnd?(); throw NetworkFailure.changed
            }
        }
        selectedReader = presentation
    }
    func openRemoteGallery(entries: [RemoteEntry], source: NetworkSource, provider: any RemoteProvider, container: String, selectedID: String?, order: GalleryOrder, epoch: UUID) async throws {
        try Task.checkCancellation()
        guard network.sources.contains(where: { $0.id == source.id && $0.revision == source.revision }), await RemoteGalleryLoader.shared.epoch(source.id) == epoch else { throw NetworkFailure.changed }
        let directory = RemoteGalleryCatalog.persistentDirectory(container, kind: source.kind)
        let stableID = directory.flatMap { try? GalleryRules.key(source: source.id, kind: source.kind, directory: $0) }
        let id = stableID ?? ResourceID(sourceID: source.id, objectID: "session-gallery-" + UUID().uuidString)
        let displayPath = container.components(separatedBy: "?")[0]
        let title = displayPath.isEmpty ? source.name : (displayPath as NSString).lastPathComponent
        let historyItem = MediaItem(location: ResourceLocation(resource: id, relativePath: directory ?? ""), title: title, kind: .gallery, sourceKind: source.kind, size: 0, modified: Date(), capabilities: [.read])
        let permitted = stableID != nil && historyAuthorization.permits(historyItem) && catalog.historyPolicy.permits(historyItem)
        let saved = permitted ? catalog.progress.first(where: { $0.id == id })?.progress.reading : nil
        let pages = GalleryRules.remote(entries, directory: [.webDAV, .smb].contains(source.kind) ? directory : nil, kind: source.kind)
        var effectiveOrder = order
        let sortKey = "reader_sort_" + ReaderInput.bookID(id).uuidString
        if selectedID == nil, permitted, preferences.has(sortKey) {
            let field = SortField.allCases[min(2, max(0, preferences.integer(sortKey)))]
            effectiveOrder = .sorted(field, descending: preferences.bool("reader_descending_" + ReaderInput.bookID(id).uuidString))
        }
        let requestedOrder = effectiveOrder
        let plan = try await Task.detached { try GalleryRules.plan(pages, order: requestedOrder, selectedID: selectedID, saved: saved, anchor: ReaderInput.anchor) }.value
        var lookup: [String: RemoteEntry] = [:]
        for page in plan.pages { if entries.indices.contains(page.originalIndex) { lookup[page.id] = entries[page.originalIndex] } }
        try Task.checkCancellation()
        try await galleryPresentation(id: id, title: title, kind: source.kind, input: .remoteGallery(plan, lookup, provider, revision: source.revision, epoch: epoch, container: container, cache: permitted ? GalleryHistoryPermit(historyAuthorization, item: historyItem) : nil), persistent: permitted)
    }
    private func openFilesGallery(source id: UUID, directory: String, selectedID: String?, legacy: ReadingProgress? = nil) async throws {
        guard let source = catalog.sources.first(where: { $0.id == id && $0.availability == .available }) else { throw DocumentError.unavailable }
        let resource = try GalleryRules.key(source: id, kind: .files, directory: directory)
        let item = MediaItem(location: ResourceLocation(resource: resource, relativePath: directory), title: directory.isEmpty ? source.name : (directory as NSString).lastPathComponent, kind: .gallery, sourceKind: .files, size: 0, modified: Date(), capabilities: [.read])
        let permitted = historyAuthorization.permits(item) && catalog.historyPolicy.permits(item)
        let saved = permitted ? (catalog.progress.first(where: { $0.id == resource })?.progress.reading ?? legacy) : nil
        let preferences = (try? FolderPreferences.key(source: id, directory: directory)).flatMap { catalog.folders[$0] } ?? FolderPreferences()
        let items = media, favorites = favorites
        var order: GalleryOrder = .server
        let sortKey = "reader_sort_" + ReaderInput.bookID(resource).uuidString
        if selectedID == nil, permitted, self.preferences.has(sortKey) {
            order = .sorted(SortField.allCases[min(2, max(0, self.preferences.integer(sortKey)))], descending: self.preferences.bool("reader_descending_" + ReaderInput.bookID(resource).uuidString))
        }
        let requestedOrder = order
        let plan = try await Task.detached {
            try GalleryRules.plan(GalleryRules.files(items, source: id, directory: directory, preferences: preferences, favorites: favorites), order: requestedOrder, selectedID: selectedID, saved: saved, anchor: ReaderInput.anchor)
        }.value
        let resolved = try await filesAccess.lease(source)
        if resolved.source != source { try await index?.setSource(resolved.source, items: nil) }
        try await galleryPresentation(id: resource, title: item.title, kind: .files, input: .filesGallery(plan, resolved.lease), persistent: permitted)
    }
    func favorite(_ items: [MediaItem], value: Bool = true) {
        guard let index = index else { return }
        let valid = SelectionRules.eligible(.favorite, items: items).map(\.id)
        execute { try await index.favorite(valid, value: value) }
    }
    func batch(_ action: SelectionAction, ids: Set<ResourceID>) {
        guard let store = store else { return }
        execute {
            let current = self.media.filter { ids.contains($0.id) }
            for item in SelectionRules.eligible(action, items: current) {
                guard let book = item.book else { continue }
                switch action {
                case .trash: try await store.move(book.id, toTrash: true)
                case .restore: try await store.move(book.id, toTrash: false)
                case .delete: try await store.delete(book.id)
                default: break
                }
            }
        }
    }
    func move(_ book: Book, trash: Bool) { batch(trash ? .trash : .restore, ids: [.imported(book.id)]) }
    func delete(_ book: Book) { batch(.delete, ids: [.imported(book.id)]) }
    func rememberSearch(_ query: String) { guard let index = index else { return }; execute { try await index.search(query) } }
    func saveFolder(_ key: String, preferences: FolderPreferences) { guard let index = index else { return }; execute { try await index.setFolder(key, preferences: preferences) } }
    func policy(_ policy: HistoryPolicy) {
        guard !busy, let index = index else { return }
        historyAuthorization.set(policy); network.historyChanged()
        router.historyPolicyChanged()
        execute { try await index.setPolicy(policy) }
    }
    func privacy(_ policy: PrivacyPolicy) { guard !busy, let index = index else { return }; PrivacyAuthorization.shared.set(policy); network.privacyChanged(); execute { try await index.setPrivacy(policy) } }
    func setMaintenance(_ value: Bool) { busy = value }
    func clearHistory(_ id: ResourceID? = nil) {
        guard let index = index else { return }
        execute {
            try await index.clearHistory(id: id)
            if id == nil { try await index.clearSearches(); try await self.store?.clearLastRead() }
            else if let id = id, id.sourceID == ResourceID.importedSource, let book = UUID(uuidString: id.objectID) { try await self.store?.clearLastRead(book) }
        }
    }
    func clearSearches() { guard let index = index else { return }; execute { try await index.clearSearches() } }
    func removeSource(_ id: UUID) { guard let index = index else { return }; execute { try await index.removeSource(id) } }
    func didRead(_ presentation: ReaderPresentation, progress: ReadingProgress, count: Int) {
        guard presentation.input.plan == nil, let index = index else { return }
        Task {
            do { try await index.saveProgress(presentation.id, progress: MediaProgress(reading: progress, pageCount: count)) } catch { errorKey = "error_save" }
            await refresh()
        }
    }
}
