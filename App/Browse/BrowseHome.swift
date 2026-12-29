import SwiftUI

@MainActor struct BrowseHome: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var network: NetworkWorkspace
    @ObservedObject private var preferences: ReaderPreferences
    @Environment(\.themeTokens) private var theme
    init(model: AppModel) { self.model = model; network = model.network; preferences = model.preferences }
    var body: some View {
        LVScreen {
            VStack(spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) { Text("browse").font(.system(size: 22)).padding(.leading, 16); Spacer(minLength: 0); sourceActions }
                    VStack(alignment: .leading, spacing: 0) { Text("browse").font(.system(size: 22)).padding(.horizontal, 16); HStack(spacing: 0) { Spacer(minLength: 0); sourceActions } }
                }.frame(minHeight: 64).background(theme.surface)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        sourceGroup("storage") {
                            NavigationLink(value: AppRoute.folder(ResourceID.importedSource, "")) { sourceCard("app_library", icon: "Inventory2") }
                        }
                        if !network.sources.isEmpty {
                            sourceGroup("network") {
                                ForEach(network.sources) { source in
                                    NavigationLink { RemoteCatalogView(workspace: network, sourceID: source.id) } label: {
                                        sourceCard(source.name, icon: source.kind == .smb ? "Lan" : source.kind == .webDAV ? "Cloud" : source.kind == .opds ? "OPDS" : source.kind.rawValue.capitalized, localized: false)
                                    }.onLongPressGesture { favorite(source.id) }
                                }
                            }
                        }
                        if !model.catalog.sources.isEmpty {
                            sourceGroup("folders") {
                                ForEach(model.catalog.sources) { source in
                                    NavigationLink(value: AppRoute.folder(source.id, "")) { sourceCard(source.name, icon: "Folder", localized: false, detail: "source_" + source.availability.rawValue) }
                                        .onLongPressGesture { favorite(source.id) }
                                }
                            }
                        }
                    }.padding(.vertical, 12).buttonStyle(.plain)
                }.refreshable { await model.scanSources() }
            }
        }
    }
    private var sourceActions: some View {
        HStack(spacing: 0) {
            iconButton("LibraryBooks", label: "add_library_source") { model.showLocalSources(library: true) }
            iconButton("CreateNewFolder", label: "add_folder_source") { model.showLocalSources(library: false) }
            iconButton("Lan", label: "network_add_source") { model.showNetworkChooser(includeSMB: true) }
            iconButton("Cloud", label: "webdav_add") { model.editNetwork(.webDAV) }
            NavigationLink(value: AppRoute.settings("sources")) { LVMaterialIcon(name: "Settings").frame(width: 48, height: 48) }.accessibilityLabel(Text("manage_sources"))
        }.foregroundColor(theme.onSurfaceVariant)
    }
    private func iconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { LVMaterialIcon(name: icon).frame(width: 48, height: 48) }.accessibilityLabel(Text(LocalizedStringKey(label)))
    }
    private func favorite(_ id: UUID) {
        guard let index = model.index else { return }
        let resource = ResourceID(sourceID: id, objectID: "")
        let selected = model.favorites.contains(resource)
        model.execute { try await index.favorite([resource], value: !selected) }
    }
    private func sourceGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey(title)).font(.system(size: 14, weight: .medium)).foregroundColor(theme.primary).padding(.horizontal, 16)
            if preferences.bool("browser_grid") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) { content() }.padding(.horizontal, 12)
            } else { VStack(spacing: 0) { content() } }
        }
    }
    private func sourceCard(_ title: String, icon: String, localized: Bool = true, detail: String? = nil) -> some View {
        Group {
            if preferences.bool("browser_grid") {
                VStack(alignment: .leading, spacing: 8) { LVMaterialIcon(name: icon).foregroundColor(theme.primary); sourceText(title, localized: localized, detail: detail); Spacer(minLength: 0) }
                    .padding(16).frame(maxWidth: .infinity, minHeight: 120, maxHeight: 120, alignment: .topLeading)
                    .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12))
            } else {
                HStack(spacing: 16) { LVMaterialIcon(name: icon).foregroundColor(theme.primary); sourceText(title, localized: localized, detail: detail); Spacer(minLength: 0) }
                    .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.foregroundColor(theme.onSurface).contentShape(Rectangle())
    }
    private func sourceText(_ title: String, localized: Bool, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(localized ? NSLocalizedString(title, comment: "") : title).font(.system(size: 16))
            if let detail = detail { Text(LocalizedStringKey(detail)).font(.system(size: 14)).foregroundColor(theme.onSurfaceVariant) }
        }
    }
}
@MainActor struct FolderBrowser: View {
    @ObservedObject var model: AppModel
    let source: UUID
    let directory: String
    private var items: [MediaItem] { model.media.filter { $0.id.sourceID == source && !$0.trashed && (source == ResourceID.importedSource || $0.parent == directory) } }
    private var title: String { directory.isEmpty ? source == ResourceID.importedSource ? NSLocalizedString("app_library", comment: "") : model.catalog.sources.first(where: { $0.id == source })?.name ?? NSLocalizedString("folders", comment: "") : (directory as NSString).lastPathComponent }
    var body: some View {
        VStack(spacing: 0) {
            if let status = model.catalog.sources.first(where: { $0.id == source }), status.availability != .available {
                HStack { Text(LocalizedStringKey("source_" + status.availability.rawValue)); Button("reauthorize") { model.replacingSource = source; model.authorizing = true } }.padding()
            }
            MediaCollection(model: model, items: items, context: (try? FolderPreferences.key(source: source, directory: directory)) ?? source.uuidString, folderTitle: title)
        }.background(Color.clear).toolbar(.hidden, for: .navigationBar)
            .onAppear { model.router.visit(source: source, directory: directory); recordDirectory() }
    }
    private func recordDirectory() {
        guard let index = model.index else { return }
        let item = MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: source, objectID: directory), relativePath: directory), title: directory, kind: .directory, sourceKind: source == ResourceID.importedSource ? .imported : .files, size: 0, modified: Date(), capabilities: .localReadOnly)
        Task { do { try await index.record(item); await model.refresh() } catch { model.errorKey = "error_save" } }
    }
}
@MainActor struct ExplorerPanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter
    @Environment(\.themeTokens) private var theme
    private var panelTokens: LVThemeTokens {
        var palette = theme.palette; palette.background = palette.surfaceContainerHigh; palette.surface = palette.surfaceContainerHigh
        return LVThemeTokens(palette: palette)
    }
    var body: some View {
        NavigationStack {
            LVList {
                Button("appearance") { model.showThemeSelector() }
                Button("network_transfers") { model.showTransfers() }
                Section("explorer_windows") {
                    ForEach(router.windows) { window in
                        HStack {
                            Button { router.activate(window) } label: { Label(window.directory.isEmpty ? (model.catalog.sources.first(where: { $0.id == window.source })?.name ?? NSLocalizedString("app_library", comment: "")) : window.directory, systemImage: window.id == router.activeWindow ? "checkmark.rectangle" : "rectangle") }
                            Spacer(); Button { router.closeWindow(window.id) } label: { Image(systemName: "xmark.circle") }.buttonStyle(.borderless).accessibilityLabel(Text("close_window"))
                        }.listRowBackground(window.id == router.activeWindow ? theme.secondaryContainer : theme.surfaceContainerLow)
                    }
                    Button("duplicate_window") { router.duplicateWindow() }.disabled(router.windows.count >= 12)
                }
                Section("saved_folders") {
                    ForEach(model.catalog.sources) { source in Button(source.name) { router.activate(ExplorerWindow(source: source.id, directory: "")) } }
                    ForEach(model.media.filter { $0.kind == .directory && model.favorites.contains($0.id) }) { item in Button(item.title) { router.activate(ExplorerWindow(source: item.id.sourceID, directory: item.location.relativePath)) } }
                }
            }.navigationTitle("browse").toolbar { ToolbarItem(placement: .confirmationAction) { Button("done") { router.panel = false } } }
        }.environment(\.themeTokens, panelTokens)
    }
}
