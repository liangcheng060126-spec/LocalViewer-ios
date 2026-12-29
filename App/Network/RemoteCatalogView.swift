import SwiftUI
import UIKit

@MainActor struct RemoteCatalogView: View {
    @ObservedObject var workspace: NetworkWorkspace
    let sourceID: UUID
    var path = ""
    @Environment(\.themeTokens) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var searching = false
    @State private var requestGeneration = 0
    @State private var galleryTask: Task<Void, Never>?
    @State private var catalogTask: Task<Void, Never>?
    @State private var galleryLoading = false
    @State private var displayTask: Task<Void, Never>?
    @State private var displayGeneration = UUID()
    @State private var displayedEntries: [RemoteEntry] = []
    @State private var preferences = FolderPreferences()
    @State private var page = RemotePage(entries: [])
    @State private var listingProgress = GalleryPagination()
    @State private var listingEpoch: UUID?
    @State private var listingRevision = 0
    @State private var query = ""
    @State private var sort = ServerSort.name
    @State private var loading = false
    @State private var status: NetworkFailure?
    @State private var pendingDownload: RemoteEntry?
    @State private var openAfterDownload = false
    @State private var deleting: RemoteEntry?
    @State private var deletingTrash: RemoteTrashRecord?
    @State private var newFolder = ""
    @State private var creating = false
    @State private var uploading = false
    @State private var alternate = false
    @State private var trashEntries: [RemoteTrashRecord] = []
    private var source: NetworkSource? { workspace.sources.first { $0.id == sourceID } }
    var body: some View {
        LVList {
            if !query.isEmpty, source.map({ ![SourceKind.webDAV, .smb].contains($0.kind) }) == true { Text("gallery_result_scope").font(.caption).foregroundColor(theme.onSurfaceVariant) }
            if let status = status { Section { Text(LocalizedStringKey(status.key)); Button("retry") { load() }; if source?.alternate != nil { Button("network_use_alternate") { alternate = true; load() } } } }
            if preferences.grid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: CGFloat(preferences.cellWidth)), spacing: 12)], spacing: 12) {
                    ForEach(visibleEntries) { entry in entryLink(entry, grid: true) }
                }.padding(.vertical, 12)
            } else {
                ForEach(visibleEntries) { entry in entryLink(entry, grid: false) }
            }
            if page.next != nil { Button("network_next_page") { loadNext() }.disabled(loading) }
            if loading { ProgressView("loading") }
            if !loading, page.entries.isEmpty, status == nil { LVEmptyState(title: "network_empty_directory", icon: "folder") }
            if !trashEntries.isEmpty {
                Section("network_remote_trash") {
                    ForEach(trashEntries) { record in
                        HStack {
                            Text(record.name)
                            Spacer()
                            Button("restore") { operation { try await RemoteTrash.restore(record, workspace: workspace); await loadContent() } }.buttonStyle(.borderless)
                            Button("delete", role: .destructive) { deletingTrash = record }.buttonStyle(.borderless)
                        }
                    }
                }
            }
        }.toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) { folderBar }
            .task(id: source?.revision) {
                if let model = workspace.model {
                    let key = (try? FolderPreferences.key(source: sourceID, directory: path)) ?? sourceID.uuidString
                    preferences = model.catalog.folders[key] ?? FolderPreferences()
                    if model.catalog.folders[key] == nil { preferences.grid = model.preferences.bool("browser_grid") }
                }
                await loadContent()
            }.onChange(of: sort) { _ in load() }
            .refreshable { await loadContent() }
            .onChange(of: page.entries) { _ in updateDisplay() }
            .onChange(of: preferences.reversed) { _ in updateDisplay() }
            .onDisappear { galleryTask?.cancel(); catalogTask?.cancel(); displayTask?.cancel(); requestGeneration += 1 }
            .sheet(isPresented: $uploading) { DocumentPicker(folder: false) { urls in
                uploading = false
                guard let source = source else { return }
                do { for url in urls { try workspace.transfers.upload(url, source: source, directory: path) } } catch { status = HTTPTransport.failure(error) }
            } }
            .lvAlert("network_create_folder", isPresented: $creating) {
                TextField("network_folder_name", text: $newFolder)
                Button("save") { operation {
                    let target = try ResourceLocation.normalized([path, newFolder].filter { !$0.isEmpty }.joined(separator: "/"))
                    guard !newFolder.isEmpty, !newFolder.contains("/") else { throw NetworkFailure.invalidAddress }
                    let provider = try workspace.provider(sourceID); try await provider.mkdir(target); newFolder = ""; await loadContent()
                } }; Button("cancel", role: .cancel) {}
            }
            .lvConfirmationDialog("network_download_confirm", isPresented: Binding(get: { pendingDownload != nil }, set: { if !$0 { pendingDownload = nil } }), titleVisibility: .visible) {
                Button("network_download") { if let entry = pendingDownload { enqueue(entry, open: openAfterDownload) }; pendingDownload = nil }; Button("cancel", role: .cancel) {}
            }
            .lvConfirmationDialog("delete_confirm", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("delete", role: .destructive) { if let entry = deleting { operation { let provider = try workspace.provider(sourceID); try await provider.delete(entry); await loadContent() } }; deleting = nil }; Button("cancel", role: .cancel) {}
            }
            .lvConfirmationDialog("delete_confirm", isPresented: Binding(get: { deletingTrash != nil }, set: { if !$0 { deletingTrash = nil } }), titleVisibility: .visible) {
                Button("delete", role: .destructive) { if let record = deletingTrash { operation { try await RemoteTrash.delete(record, workspace: workspace); await loadContent() } }; deletingTrash = nil }; Button("cancel", role: .cancel) {}
            }
    }
    private var visibleEntries: [RemoteEntry] { displayedEntries }
    private func updateDisplay() {
        displayTask?.cancel(); let token = UUID(); displayGeneration = token
        let entries = page.entries, kind = source?.kind ?? .webDAV, preferences = preferences
        displayTask = Task {
            let values = await Task.detached { GalleryRules.catalog(entries, kind: kind, preferences: preferences) }.value
            guard !Task.isCancelled, token == displayGeneration else { return }
            displayedEntries = values
        }
    }
    private var folderBar: some View {
        HStack(spacing: 0) {
            Button { dismiss() } label: { Image(systemName: "arrow.left").frame(width: 48, height: 48) }.accessibilityLabel(Text("back"))
            if searching {
                TextField("search", text: $query).submitLabel(.search).onSubmit { workspace.model?.rememberSearch(query); load() }
            } else {
                Text(path.isEmpty ? source?.name ?? NSLocalizedString("network", comment: "") : (path as NSString).lastPathComponent).font(.system(size: 22)).lineLimit(1)
                Spacer(minLength: 0)
            }
            Button { searching.toggle(); if !searching { query = ""; load() } } label: { Image(systemName: searching ? "xmark" : "magnifyingglass").frame(width: 48, height: 48) }.accessibilityLabel(Text("search"))
            Menu {
                Button("gallery_open") { openGallery(selectedID: nil) }.disabled(loading || galleryLoading || (page.next == nil && !page.entries.contains { $0.kind == .image }))
                if source.map({ [.webDAV, .smb].contains($0.kind) }) == true {
                    Picker("sort", selection: $preferences.field) { ForEach(SortField.allCases, id: \.rawValue) { Text(LocalizedStringKey($0.label)).tag($0) } }
                    Button(preferences.reversed ? "sort_ascending" : "sort_descending") { preferences.descending[preferences.field.rawValue] = !preferences.reversed; savePreferences() }
                }
                Picker("content_mode", selection: $preferences.mode) { ForEach(BrowseMode.displayOrder, id: \.rawValue) { Text(LocalizedStringKey("browse_mode_\($0.rawValue)")).tag($0) } }
                Button(preferences.grid ? "display_list" : "display_grid") { preferences.grid.toggle(); savePreferences() }
                Picker("sort", selection: $sort) { ForEach(ServerSort.allCases, id: \.rawValue) { Text(LocalizedStringKey("network_sort_" + $0.rawValue)).tag($0) } }
                if source?.allowWrites == true, source?.catalogReadOnly == false {
                    Button("network_create_folder") { creating = true }; Button("network_upload") { uploading = true }
                }
                Button("network_transfers") { workspace.model?.showTransfers() }
            } label: { Image(systemName: preferences.grid ? "square.grid.2x2" : "list.bullet").frame(width: 48, height: 48) }.accessibilityLabel(Text("display_options"))
            Button { load() } label: { Image(systemName: "arrow.clockwise").frame(width: 48, height: 48) }.disabled(loading).accessibilityLabel(Text("refresh"))
        }.frame(height: 64).foregroundColor(theme.onSurfaceVariant).background(theme.surface)
            .onChange(of: preferences.mode) { _ in savePreferences(); updateDisplay() }
            .onChange(of: preferences.field) { _ in savePreferences(); updateDisplay() }
    }
    private func savePreferences() {
        guard let model = workspace.model, let key = try? FolderPreferences.key(source: sourceID, directory: path) else { return }
        model.saveFolder(key, preferences: preferences)
    }
    @ViewBuilder private func entryLink(_ entry: RemoteEntry, grid: Bool) -> some View {
        if entry.isDirectory {
            NavigationLink { RemoteCatalogView(workspace: workspace, sourceID: sourceID, path: entry.path) } label: { entryContent(entry, grid: grid) }.contextMenu { actions(entry) }
        } else { Button { open(entry) } label: { entryContent(entry, grid: grid) }.buttonStyle(.plain).contextMenu { actions(entry) } }
    }
    @ViewBuilder private func entryContent(_ entry: RemoteEntry, grid: Bool) -> some View {
        if grid {
            VStack(alignment: .leading, spacing: 6) {
                RemoteCover(workspace: workspace, sourceID: sourceID, entry: entry, grid: true)
                Text(entry.title).font(.system(size: 12, weight: .medium)).lineLimit(2).padding(.horizontal, 6)
            }.foregroundColor(theme.onSurface)
        } else { row(entry).padding(.vertical, 8) }
    }
    private func row(_ entry: RemoteEntry) -> some View {
        HStack(spacing: 12) {
            RemoteCover(workspace: workspace, sourceID: sourceID, entry: entry)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title).font(LVTypography.body).foregroundColor(theme.onSurface)
                if let author = entry.author, !author.isEmpty { Text(author).font(.caption).foregroundColor(theme.onSurfaceVariant) }
                if entry.size > 0 { Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)).font(.caption).foregroundColor(theme.onSurfaceVariant) }
            }
        }
    }
    @ViewBuilder private func actions(_ entry: RemoteEntry) -> some View {
        if !entry.isDirectory { Button("network_download") { download(entry, open: false) }.disabled(!entry.capabilities.contains(.download)) }
        if entry.capabilities.contains(.trash), source?.allowWrites == true {
            Button("move_to_trash", role: .destructive) { operation { try await RemoteTrash.trash(entry, workspace: workspace, sourceID: sourceID); await loadContent() } }
        }
        if entry.capabilities.contains(.delete), source?.allowWrites == true { Button("delete", role: .destructive) { deleting = entry } }
    }
    private func download(_ entry: RemoteEntry, open: Bool) {
        if TransferRules.requiresConfirmation(entry) { openAfterDownload = open; pendingDownload = entry }
        else { enqueue(entry, open: open) }
    }
    private func open(_ entry: RemoteEntry) {
        guard entry.capabilities.contains(.read) else { status = .permission; return }
        if entry.kind == .image { openGallery(selectedID: entry.id); return }
        if [.video, .audio, .playlist].contains(entry.kind) {
            guard let generation = workspace.model?.playback.openRemote(entry, siblings: page.entries, sourceID: sourceID), entry.kind != .playlist, let source = source else { return }
            let initialNext = page.next
            operation {
                let provider = try workspace.provider(sourceID)
                guard let http = provider as? HTTPRemoteProvider else { return }
                var next = initialNext, seen = Set<URL>(), total = page.entries.count
                while let target = next {
                    try Task.checkCancellation()
                    guard workspace.sources.contains(where: { $0.id == sourceID && $0.revision == source.revision }), seen.insert(target).inserted, total < 20_000 else { throw NetworkFailure.changed }
                    let result = try await http.nextPage(target)
                    total += result.entries.count
                    guard total <= 20_000 else { throw NetworkFailure.tooLarge }
                    try workspace.model?.playback.appendRemote(result.entries, sourceID: sourceID, kind: entry.kind, generation: generation)
                    next = result.next
                }
            }
        } else { download(entry, open: true) }
    }
    private func enqueue(_ entry: RemoteEntry, open: Bool) {
        guard let source = source else { return }
        do { try workspace.transfers.download(entry, source: source, open: open) } catch { status = HTTPTransport.failure(error) }
    }
    private func load() { catalogTask?.cancel(); catalogTask = Task { await loadContent() } }
    private func openGallery(selectedID: String?) {
        galleryTask?.cancel(); catalogTask?.cancel(); requestGeneration += 1; loading = false
        let token = requestGeneration, initial = page, initialQuery = query, initialProgress = listingProgress, initialEpoch = listingEpoch, initialRevision = listingRevision
        galleryLoading = true
        galleryTask = Task {
            defer { if token == requestGeneration { galleryLoading = false } }
            do {
                guard let source = source else { throw NetworkFailure.notFound }
                let provider = try workspace.provider(sourceID), epoch = await RemoteGalleryLoader.shared.epoch(sourceID)
                guard initialEpoch == epoch, initialRevision == source.revision else { throw NetworkFailure.changed }
                var container = path, first = initial
                var progress: GalleryPagination? = initialProgress
                if [.webDAV, .smb].contains(source.kind), !initialQuery.isEmpty {
                    if let selectedID = selectedID, let selected = initial.entries.first(where: { $0.id == selectedID }) {
                        container = GalleryRules.parent(try ResourceLocation.normalized(selected.path))
                    }
                    first = try await provider.list(container, query: "", sort: sort); progress = nil
                }
                if !initialQuery.isEmpty, ![SourceKind.webDAV, .smb].contains(source.kind) { container += "?gallery-search" }
                let listing = try await RemoteGalleryCatalog.complete(first, provider: provider, progress: progress)
                try Task.checkCancellation()
                guard token == requestGeneration, let model = workspace.model else { return }
                let order: GalleryOrder = [.webDAV, .smb].contains(source.kind) ? .sorted(preferences.field, descending: preferences.reversed) : .server
                try await model.openRemoteGallery(entries: listing.entries, source: source, provider: provider, container: container, selectedID: selectedID, order: order, epoch: epoch)
                if container == path, initialQuery.isEmpty, query.isEmpty { page = RemotePage(entries: listing.entries, search: initial.search, searchDescription: initial.searchDescription); listingProgress = listing.pagination }
                status = nil
            } catch { if !Task.isCancelled, token == requestGeneration { status = HTTPTransport.failure(error) } }
        }
    }
    private func loadContent() async {
        galleryTask?.cancel(); galleryLoading = false; requestGeneration += 1
        let token = requestGeneration
        loading = true; defer { if token == requestGeneration { loading = false } }
        do {
            guard let source = source else { throw NetworkFailure.notFound }
            let provider: any RemoteProvider
            if alternate { provider = try await workspace.alternateProvider(sourceID); alternate = false }
            else { provider = try workspace.provider(sourceID) }
            let epoch = await RemoteGalleryLoader.shared.epoch(sourceID)
            let identity = try await provider.test(); try workspace.recordIdentity(sourceID, identity: identity)
            let result = try await provider.list(path, query: query, sort: sort)
            guard workspace.sources.contains(where: { $0.id == sourceID && $0.revision == source.revision }) else { throw NetworkFailure.changed }
            try Task.checkCancellation(); guard token == requestGeneration else { return }
            guard epoch == (await RemoteGalleryLoader.shared.epoch(sourceID)) else { throw NetworkFailure.changed }
            var progress = GalleryPagination(); try progress.append(count: result.entries.count, next: result.next?.absoluteString)
            page = result; listingProgress = progress; listingEpoch = epoch; listingRevision = source.revision; status = nil; updateDisplay()
            trashEntries = try RemoteTrash.records(sourceID)
        } catch { if !Task.isCancelled, token == requestGeneration { status = HTTPTransport.failure(error) } }
    }
    private func loadNext() {
        guard let next = page.next, !loading else { return }
        galleryTask?.cancel(); galleryLoading = false; requestGeneration += 1
        let token = requestGeneration
        loading = true
        catalogTask = Task {
            defer { if token == requestGeneration { loading = false } }
            do {
                let provider = try workspace.provider(sourceID)
                guard let http = provider as? HTTPRemoteProvider else { throw NetworkFailure.malformed }
                guard listingProgress.count < GalleryBudget.listingCount, listingProgress.batches < GalleryBudget.listingBatches else { throw NetworkFailure.tooLarge }
                let result = try await http.nextPage(next)
                try Task.checkCancellation(); guard token == requestGeneration else { return }
                guard listingEpoch == (await RemoteGalleryLoader.shared.epoch(sourceID)), source?.revision == listingRevision else { throw NetworkFailure.changed }
                var progress = listingProgress; try progress.append(count: result.entries.count, next: result.next?.absoluteString)
                listingProgress = progress
                page.entries += result.entries; page.next = result.next
            } catch { if !Task.isCancelled, token == requestGeneration { status = HTTPTransport.failure(error) } }
        }
    }
    private func operation(_ action: @escaping @MainActor () async throws -> Void) {
        Task { do { try await action() } catch { status = HTTPTransport.failure(error) } }
    }
}

@MainActor private struct RemoteCover: View {
    @ObservedObject var workspace: NetworkWorkspace
    let sourceID: UUID
    let entry: RemoteEntry
    var grid = false
    @Environment(\.themeTokens) private var theme
    @State private var image: UIImage?
    private var identity: String {
        RemoteGalleryLoader.digest([sourceID.uuidString, String(workspace.sources.first { $0.id == sourceID }?.revision ?? 0), entry.id, entry.validator ?? "", String(entry.size), entry.cover?.absoluteString ?? "", String(workspace.galleryGeneration), String(workspace.artworkGeneration)])
    }
    var body: some View {
        Group {
            if PrivacyAuthorization.shared.policy.serverArtwork, let image = image { Image(uiImage: image).resizable().scaledToFit() }
            else { Image(systemName: entry.isDirectory ? "folder" : entry.kind == .image ? "photo" : "doc").font(.title2).foregroundColor(theme.onSurfaceVariant) }
        }.frame(width: grid ? nil : 56, height: grid ? nil : 56).aspectRatio(1, contentMode: .fit).frame(maxWidth: grid ? .infinity : nil).background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: grid ? 20 : 12)).task(id: identity) {
            image = nil
            let binding = identity
            guard PrivacyAuthorization.shared.policy.serverArtwork else { return }
            guard entry.cover != nil || (entry.kind == .image && entry.capabilities.contains(.read)) else { return }
            do {
                try await Task.sleep(nanoseconds: 150_000_000)
                let provider = try workspace.provider(sourceID)
                let epoch = await RemoteGalleryLoader.shared.epoch(sourceID)
                let loaded = try await RemoteThumbnailLoader.shared.image(entry: entry, provider: provider, epoch: epoch)
                try Task.checkCancellation()
                guard binding == identity, PrivacyAuthorization.shared.policy.serverArtwork else { return }
                image = loaded
            } catch { if !Task.isCancelled, binding == identity { image = nil } }
        }.onDisappear { image = nil }
    }
}
