import Foundation
import Combine

struct ReaderPresentation: Identifiable {
    var id: ResourceID { item.id }
    let item: MediaItem
    let book: Book
    let url: URL
    let lease: FilesLease?
}
@MainActor final class AppModel: ObservableObject {
    @Published private(set) var books: [Book] = []
    @Published private(set) var catalog = CatalogSnapshot()
    @Published private(set) var busy = false
    @Published var errorKey: String?
    @Published var selectedReader: ReaderPresentation?
    var pendingReaderID: ResourceID?
    @Published var preview: ReaderPresentation?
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
        execute {
            let (url, lease) = try await self.resolve(item)
            try await self.index?.record(item)
            let book = item.book ?? Book(id: UUID(), title: item.title, kind: .image, sourceName: url.lastPathComponent, fingerprint: item.id.objectID, pageCount: 0, imported: item.modified)
            let presentation = ReaderPresentation(item: item, book: book, url: url, lease: lease)
            if item.kind.readerKind != nil { self.selectedReader = presentation } else { self.preview = presentation }
        }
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
        historyAuthorization.set(policy)
        router.historyPolicyChanged()
        execute { try await index.setPolicy(policy) }
    }
    func privacy(_ policy: PrivacyPolicy) { guard !busy, let index = index else { return }; PrivacyAuthorization.shared.set(policy); execute { try await index.setPrivacy(policy) } }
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
        guard let index = index else { return }
        Task {
            do { try await index.saveProgress(presentation.id, progress: MediaProgress(reading: progress, pageCount: count)) } catch { errorKey = "error_save" }
            await refresh()
        }
    }
}
