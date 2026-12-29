import SwiftUI
import UIKit

private struct ScrollAnchorsKey: PreferenceKey {
    static var defaultValue: [ResourceID: CGFloat] = [:]
    static func reduce(value: inout [ResourceID: CGFloat], nextValue: () -> [ResourceID: CGFloat]) { value.merge(nextValue(), uniquingKeysWith: { $1 }) }
}
private struct CoverRequest: Hashable { let id: ResourceID; let modified: Date; let size: Int64 }
@MainActor struct MediaCover: View {
    let item: MediaItem
    let favorite: Bool
    let ratio: CoverRatio
    var model: AppModel?
    @State private var image: UIImage?
    @Environment(\.themeTokens) private var theme
    private var aspect: CGFloat {
        if ratio == .square { return 1 }
        if ratio == .natural, let image = image { return min(3, max(0.33, image.size.width / max(1, image.size.height))) }
        if ratio == .galleryPortrait && ![MediaKind.gallery, .archive].contains(item.kind) { return 1 }
        return 1 / sqrt(2)
    }
    var body: some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                theme.surfaceContainerHigh
                if PrivacyAuthorization.shared.policy.coverCache, let image = image { Image(uiImage: image).resizable().scaledToFit() }
                else { Image(systemName: item.kind == .directory ? "folder" : item.kind == .audio ? "music.note" : item.kind == .video ? "film" : "book.closed").font(.largeTitle).foregroundColor(theme.accent) }
            }.aspectRatio(aspect, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: aspect == 1 ? 20 : 12))
            if favorite { Image(systemName: "star.fill").foregroundColor(theme.onSecondaryContainer).padding(6).background(theme.secondaryContainer).clipShape(Circle()).padding(4).accessibilityLabel(Text("favorite")) }
            if let book = item.book, book.pageCount > 0 {
                Text("\(book.pageCount)").font(.system(size: 11)).padding(.horizontal, 4).frame(minWidth: 28, minHeight: 20).foregroundColor(theme.onError).background(theme.error, in: Capsule()).padding(4)
            }
        }.task(id: CoverRequest(id: item.id, modified: item.modified, size: item.size)) {
            image = nil
            guard PrivacyAuthorization.shared.policy.coverCache else { return }
            guard let id = item.book?.id else { return }
            let loaded = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
                return UIImage(contentsOfFile: cache.appendingPathComponent("Covers").appendingPathComponent(id.uuidString + ".jpg").path)
            }.value
            if let loaded = loaded { if !Task.isCancelled { image = loaded } }
            else if let model = model {
                do {
                    let (url, lease) = try await model.resolve(item)
                    let data = try await CoverLoader.shared.load(url: url, id: id)
                    withExtendedLifetime(lease) {}
                    if !Task.isCancelled { image = UIImage(data: data) }
                } catch { /* Keep the format icon; opening exposes a retryable source error. */ }
            }
        }
    }
}
@MainActor struct MediaCollection: View {
    @ObservedObject var model: AppModel
    let items: [MediaItem]
    let context: String
    var librarySections = false
    var trash = false
    var searchItems: [MediaItem]?
    var header: AnyView?
    var emptyLibrary = false
    var externalQuery: Binding<String>?
    var clearHistory: (() -> Void)?
    var folderTitle: String?
    @State private var searchingFolder = false
    @Environment(\.dismiss) private var dismiss
    @State private var localQuery = ""
    private var query: String { externalQuery?.wrappedValue ?? localQuery }
    private var queryBinding: Binding<String> { externalQuery ?? $localQuery }
    @State private var preferences = FolderPreferences()
    @State private var selection = Set<ResourceID>()
    @State private var selecting = false
    @State private var confirmation: SelectionAction?
    @State private var package: ExportPackage?
    @State private var recentExpanded = false
    @State private var favoritesExpanded = false
    @State private var restoredAnchor = false
    @Environment(\.themeTokens) private var theme
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var visible: [MediaItem] { BrowserRules.sorted((query.isEmpty ? items : searchItems ?? items).filter { SearchRules.matches($0, query: query) && BrowserRules.accepts($0.kind, mode: preferences.mode) }, preferences: preferences, favorites: model.favorites) }
    private var selected: [MediaItem] { model.media.filter { selection.contains($0.id) } }
    private var searchSuggestions: [String] {
        guard model.historyAuthorization.permitsSearch(), model.catalog.historyPolicy.enabled, model.catalog.historyPolicy.recordSearches else { return [] }
        return model.catalog.searches
    }
    private var title: String { selecting ? String(format: NSLocalizedString("selected_count", comment: ""), selection.count) : trash ? "trash" : context.hasPrefix("history:") ? "history" : librarySections ? "library" : "browse" }
    var body: some View {
        VStack(spacing: 0) {
            if let folderTitle = folderTitle { folderBar(folderTitle) } else {
            LVCapsuleSearchBar(title, query: queryBinding, prompt: context.hasPrefix("history:") ? "search_history" : "search_library", suggestions: searchSuggestions, submit: { model.rememberSearch(query) }) {
                if selecting {
                    Button { selecting = false; selection = [] } label: { Image(systemName: "xmark") }.accessibilityLabel(Text("cancel"))
                } else {
                    if clearHistory != nil {
                        Button { changeLayout() } label: { Image(systemName: preferences.grid ? "square.grid.2x2" : "list.bullet") }.accessibilityLabel(Text("display_options"))
                    } else { displayMenu.onLongPressGesture { changeLayout() } }
                }
            } trailing: {
                if let clearHistory = clearHistory {
                    Button(action: clearHistory) { Image(systemName: "trash") }.disabled(model.catalog.history.isEmpty).accessibilityLabel(Text("clear_history"))
                } else {
                    Button { Task { await model.scanSources() } } label: { Image(systemName: "arrow.clockwise") }.disabled(model.busy).accessibilityLabel(Text("refresh"))
                }
            }
            }
            if let header = header { header }
            if visible.isEmpty { emptyState }
            else {
                mediaContent
            }
        }.background(theme.background.ignoresSafeArea())
        .onChange(of: model.preferences.revision) { _ in
            if librarySections || context.hasPrefix("history:") {
                preferences.grid = model.preferences.bool("browser_grid")
                preferences.cellWidth = model.preferences.integer("browser_cell_width")
            }
        }
        .onChange(of: context) { _ in selecting = false; selection = [] }
        .safeAreaInset(edge: .bottom) { if selecting { selectionBar } }
        .sheet(item: $package) { ExportSheet(package: $0) }
        .lvConfirmationDialog("batch_confirm", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible) {
            if let action = confirmation {
                Button(LocalizedStringKey(action == .delete ? "delete_permanently" : "move_trash"), role: .destructive) { model.batch(action, ids: selection); selection = []; confirmation = nil }
            }
            Button("cancel", role: .cancel) { confirmation = nil }
        }
    }
    private func changeLayout() {
        preferences.grid.toggle()
        if librarySections || context.hasPrefix("history:") { model.preferences.set("browser_grid", preferences.grid) }
        else { persist() }
    }
    private func folderBar(_ title: String) -> some View {
        HStack(spacing: 0) {
            Button { if selecting { selecting = false; selection = [] } else { dismiss() } } label: { Image(systemName: selecting ? "xmark" : "arrow.left").frame(width: 48, height: 48) }.accessibilityLabel(Text("back"))
            if searchingFolder {
                TextField("search", text: queryBinding).submitLabel(.search).onSubmit { model.rememberSearch(query) }
            } else { Text(title).font(.system(size: 22)).lineLimit(1); Spacer(minLength: 0) }
            Button { searchingFolder.toggle(); if !searchingFolder { queryBinding.wrappedValue = "" } } label: { Image(systemName: searchingFolder ? "xmark" : "magnifyingglass").frame(width: 48, height: 48) }.accessibilityLabel(Text("search"))
            displayMenu.frame(width: 48, height: 48)
            Button { Task { await model.scanSources() } } label: { Image(systemName: "arrow.clockwise").frame(width: 48, height: 48) }.disabled(model.busy).accessibilityLabel(Text("refresh"))
        }.frame(height: 64).foregroundColor(theme.onSurfaceVariant).background(theme.surface)
    }
    private var mediaContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if librarySections && query.isEmpty { libraryStrips }
                    if preferences.grid {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: CGFloat(preferences.cellWidth)), spacing: sizeClass == .regular ? 16 : 12)], alignment: .leading, spacing: 12) {
                            ForEach(visible) { item in cell(item, grid: true).id(item.id) }
                        }
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: UIDevice.current.userInterfaceIdiom == .pad ? (UIScreen.main.bounds.width > UIScreen.main.bounds.height ? 3 : 2) : (UIScreen.main.bounds.width > UIScreen.main.bounds.height ? 2 : 1)), alignment: .leading, spacing: 12) {
                            ForEach(visible) { item in cell(item, grid: false).id(item.id) }
                        }
                    }
                }.padding(sizeClass == .regular ? 20 : 12)
            }.scrollDismissesKeyboard(.interactively).coordinateSpace(name: context).background(theme.background)
                .onPreferenceChange(ScrollAnchorsKey.self) { values in
                    guard restoredAnchor else { return }
                    if let nearest = values.filter({ $0.value >= -10 }).min(by: { a, b in a.value == b.value ? a.key.objectID < b.key.objectID : a.value < b.value }) { model.router.setAnchor(nearest.key, key: context) }
                }
                .onAppear {
                    preferences = (librarySections || context.hasPrefix("history:")) ? defaultPreferences : model.catalog.folders[context] ?? defaultPreferences
                    restore(proxy)
                }
                .onChange(of: context) { _ in
                    preferences = (librarySections || context.hasPrefix("history:")) ? defaultPreferences : model.catalog.folders[context] ?? defaultPreferences
                    restoredAnchor = false
                    restore(proxy)
                }
                .onChange(of: visible.count) { _ in restore(proxy) }
        }
    }
    private func restore(_ proxy: ScrollViewProxy) {
        guard !restoredAnchor, !visible.isEmpty else { return }
        restoredAnchor = true
        if let anchor = model.router.anchor(context), visible.contains(where: { $0.id == anchor }) { DispatchQueue.main.async { proxy.scrollTo(anchor, anchor: .top) } }
    }
    private var defaultPreferences: FolderPreferences {
        var result = FolderPreferences()
        result.grid = model.preferences.bool("browser_grid")
        result.ratio = CoverRatio.allCases[min(3, max(0, model.preferences.integer("browser_ratio")))]
        result.cellWidth = min(200, max(50, model.preferences.integer("browser_cell_width")))
        result.subtitle = SubtitleMode.allCases[min(3, max(0, model.preferences.integer("browser_subtitle")))]
        if librarySections || context.hasPrefix("history:") { result.field = .date; result.descending["date"] = true }
        return result
    }
    private func persist() { model.saveFolder(context, preferences: preferences) }
    private var displayMenu: some View {
        Menu {
            Button(selecting ? "cancel" : "select") { selecting.toggle(); selection = [] }
            if !trash { ImportMenu(model: model) }
            if librarySections {
                Button("appearance") { model.showThemeSelector() }
                Button("add_media_source") { model.showAddMediaSources() }
                Button("directory_grouping") { model.router.grouped.toggle() }
            }
            Button(preferences.grid ? "display_list" : "display_grid") { changeLayout() }
            Picker("cover_ratio", selection: $preferences.ratio) { ForEach(CoverRatio.allCases, id: \.rawValue) { Text(LocalizedStringKey($0.label)).tag($0) } }.onChange(of: preferences.ratio) { _ in persist() }
            Picker("subtitle", selection: $preferences.subtitle) { ForEach(SubtitleMode.allCases, id: \.rawValue) { Text(LocalizedStringKey($0.label)).tag($0) } }.onChange(of: preferences.subtitle) { _ in persist() }
            ForEach(SortField.allCases, id: \.rawValue) { field in Button(LocalizedStringKey(field.label)) { preferences.field = field; persist() } }
            Button(preferences.reversed ? "sort_ascending" : "sort_descending") { preferences.descending[preferences.field.rawValue] = !preferences.reversed; persist() }
            Toggle("favorites_first", isOn: $preferences.favoritesFirst).onChange(of: preferences.favoritesFirst) { _ in persist() }
            Picker("content_mode", selection: $preferences.mode) { ForEach(BrowseMode.displayOrder, id: \.rawValue) { Text(LocalizedStringKey("browse_mode_\($0.rawValue)")).tag($0) } }.onChange(of: preferences.mode) { _ in persist() }
            Button("refresh") { Task { await model.scanSources() } }
        } label: { Image(systemName: preferences.grid ? "square.grid.2x2" : "list.bullet") }.accessibilityLabel(Text("display_options"))
    }
    @ViewBuilder private var libraryStrips: some View {
        if !recentItems.isEmpty { DisclosureGroup("recent_opened", isExpanded: $recentExpanded) { strip(recentItems) }.foregroundColor(theme.primary) }
        let favoriteItems = shelfItems.filter { model.favorites.contains($0.id) } + favoriteSourceItems
        if !favoriteItems.isEmpty { DisclosureGroup("favorites", isExpanded: $favoritesExpanded) { strip(favoriteItems) }.foregroundColor(theme.primary) }
        if emptyLibrary { LVAddMediaSourceButton(model: model).frame(maxWidth: .infinity).padding(.vertical, 16) }
        if librarySections { Text(LocalizedStringKey(model.router.libraryVideo ? "videos" : "photos")).font(.system(size: 22)).foregroundColor(theme.onSurface) }
    }
    private var recentItems: [MediaItem] {
        let lookup = Dictionary(uniqueKeysWithValues: shelfItems.map { ($0.id, $0) })
        return Array(model.catalog.history.filter { !$0.directory }.sorted { $0.date > $1.date }.compactMap { lookup[$0.id] }.prefix(50))
    }
    private var favoriteSourceItems: [MediaItem] {
        let local = model.catalog.sources.map { source in
            MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: source.id, objectID: ""), relativePath: ""), title: source.name,
                      kind: .directory, sourceKind: .files, size: 0, modified: .distantPast, capabilities: .localReadOnly)
        }
        let remote = model.network.sources.map { source in
            MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: source.id, objectID: ""), relativePath: ""), title: source.name,
                      kind: .directory, sourceKind: source.kind, size: 0, modified: .distantPast, capabilities: .localReadOnly)
        }
        return (local + remote).filter { model.favorites.contains($0.id) }
    }
    private var shelfItems: [MediaItem] {
        let books = Set(items.compactMap { $0.book?.id }), ids = Set(items.map(\.id))
        return items + model.media.filter { item in
            !ids.contains(item.id) && item.sourceKind != .imported && item.sourceKind != .files && item.book.map { books.contains($0.id) } == true
        }
    }
    private func strip(_ values: [MediaItem]) -> some View {
        LazyVGrid(columns: preferences.grid ? [GridItem(.adaptive(minimum: CGFloat(preferences.cellWidth)), spacing: 12)] : [GridItem(.flexible())], spacing: 12) {
            ForEach(values) { item in cell(item, grid: preferences.grid) }
        }
    }
    private func subtitle(_ item: MediaItem) -> String {
        switch preferences.subtitle {
        case .filename: return (item.location.relativePath as NSString).lastPathComponent
        case .author: return item.book?.comic?.writer ?? NSLocalizedString(item.kind.label, comment: "")
        case .series: return [item.book?.comic?.series, item.book?.comic?.number].compactMap { $0 }.joined(separator: " · ")
        case .info: return ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file) + " · " + NSLocalizedString(item.kind.label, comment: "")
        }
    }
    private func cell(_ item: MediaItem, grid: Bool) -> some View {
        Button {
            if selecting { toggle(item.id) }
            else if item.kind == .directory { model.router.selected = .browse; model.router.browsePath.append(.folder(item.id.sourceID, item.location.relativePath)) }
            else { open(item) }
        } label: {
            LVMediaCard(grid: grid, tablet: sizeClass == .regular) {
                MediaCover(item: item, favorite: model.favorites.contains(item.id), ratio: preferences.ratio, model: model)
            } detail: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(grid ? LVTypography.label : LVTypography.body).lineLimit(item.book?.comic == nil ? 2 : 3)
                    Text(subtitle(item)).font(.system(size: grid ? 11 : 14)).foregroundColor(theme.onSurfaceVariant).lineLimit(1)
                }
            }.background(grid && model.preferences.bool("browser_grid_cards") ? theme.surfaceContainerHigh : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .topLeading) { if selecting { Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle").font(.system(size: 24)).foregroundColor(theme.onPrimary).padding(4).background(theme.primary, in: Circle()) } }
        }.buttonStyle(.plain)
            .onLongPressGesture { selecting = true; selection.insert(item.id) }
            .contextMenu {
                Button(model.favorites.contains(item.id) ? "unfavorite" : "favorite") { model.favorite([item], value: !model.favorites.contains(item.id)) }.disabled(!SelectionRules.permits(.favorite, item: item))
                Button("share") { export([item], save: false) }.disabled(!SelectionRules.permits(.share, item: item))
                Button("save_as") { export([item], save: true) }.disabled(!SelectionRules.permits(.export, item: item))
                if context.hasPrefix("history:") { Button("remove_history", role: .destructive) { model.clearHistory(item.id) } }
                if item.kind == .archive { NavigationLink("browse_archive", value: AppRoute.archive(item.id)) }
                if item.sourceKind == .files { NavigationLink("open_directory", value: AppRoute.folder(item.id.sourceID, item.kind == .directory || item.kind == .gallery ? item.location.relativePath : item.parent)) }
                if trash { Button("restore") { model.batch(.restore, ids: [item.id]) }; Button("delete_permanently", role: .destructive) { selection = [item.id]; confirmation = .delete } }
                else { Button("move_trash", role: .destructive) { selection = [item.id]; confirmation = .trash }.disabled(!SelectionRules.permits(.trash, item: item)) }
            }
            .background(GeometryReader { geometry in Color.clear.preference(key: ScrollAnchorsKey.self, value: [item.id: geometry.frame(in: .named(context)).minY]) })
    }
    private func toggle(_ id: ResourceID) { if selection.contains(id) { selection.remove(id) } else { selection.insert(id) } }
    private func open(_ item: MediaItem) {
        guard [.audio, .video].contains(item.kind) else { model.open(item); return }
        if context.hasPrefix("history:") { model.playback.openHistory(item); return }
        let siblings = model.media.filter { $0.id.sourceID == item.id.sourceID && ($0.sourceKind == .imported || $0.parent == item.parent) && $0.kind == item.kind && !$0.hidden && !$0.trashed }
        model.playback.open(item, siblings: BrowserRules.sorted(siblings, preferences: preferences, favorites: model.favorites))
    }
    private var selectionBar: some View {
        LVSelectionBar { VStack(spacing: 8) {
            HStack {
                Text(String(format: NSLocalizedString("selected_count", comment: ""), selection.count))
                Spacer(); Button("select_all") { selection = Set(visible.map(\.id)) }; Button("invert_selection") { selection = Set(visible.map(\.id)).subtracting(selection) }
            }
            HStack {
                actionButton(.favorite, key: "favorite") { model.favorite(selected) }
                actionButton(.export, key: "save_as") { export(selected, save: true) }
                actionButton(.share, key: "share") { export(selected, save: false) }
                if trash { actionButton(.restore, key: "restore") { model.batch(.restore, ids: selection) }; actionButton(.delete, key: "delete_permanently") { confirmation = .delete } }
                else { actionButton(.trash, key: "move_trash") { confirmation = .trash } }
            }.font(.caption)
        } }.disabled(model.busy)
    }
    private func actionButton(_ action: SelectionAction, key: String, perform: @escaping () -> Void) -> some View {
        let count = SelectionRules.eligible(action, items: selected).count
        return Button(action: perform) { VStack { Text(LocalizedStringKey(key)); Text(String(format: NSLocalizedString("eligible_skipped", comment: ""), count, selected.count - count)).font(.caption2) } }.disabled(count == 0)
    }
    private func export(_ items: [MediaItem], save: Bool) {
        let eligible = SelectionRules.eligible(save ? .export : .share, items: items)
        model.execute {
            var urls: [URL] = [], leases: [FilesLease] = []
            for item in eligible { let (url, lease) = try await model.resolve(item); urls.append(url); if let lease = lease { leases.append(lease) } }
            package = try await FileActions.shared.prepare(urls, save: save)
            withExtendedLifetime(leases) {}
        }
    }
    @ViewBuilder private var emptyState: some View {
        if emptyLibrary && query.isEmpty {
            LVAddMediaSourceButton(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !query.isEmpty && librarySections {
            Text(LocalizedStringKey(model.router.libraryVideo ? "video_not_found" : "media_not_found")).font(.system(size: 24)).foregroundColor(theme.onSurfaceVariant).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            LVEmptyState(title: !query.isEmpty ? "search_no_results" : trash ? "trash_empty" : context.hasPrefix("history:") ? "history_empty" : librarySections ? "category_empty" : "directory_empty",
                icon: !query.isEmpty ? "magnifyingglass" : trash ? "trash" : context.hasPrefix("history:") ? "clock.arrow.circlepath" : "folder", prominent: context.hasPrefix("history:"))
        }
    }

}
@MainActor struct ImportMenu: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Menu {
            Button("import_files") { model.importFolder = false; model.importing = true }
            Button("import_folder") { model.importFolder = true; model.importing = true }
            Button("authorize_folder") { model.showLocalSources(library: true) }
            Button("network_add_source") { model.showNetworkChooser(includeSMB: true) }
        } label: { Image(systemName: "plus") }.disabled(model.busy || model.store == nil).accessibilityLabel(Text("import_files"))
    }
}
