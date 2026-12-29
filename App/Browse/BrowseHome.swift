import SwiftUI

@MainActor struct BrowseHome: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var network: NetworkWorkspace
    @Environment(\.themeTokens) private var theme
    init(model: AppModel) { self.model = model; network = model.network }
    var body: some View {
        LVScreen {
            VStack(spacing: 0) {
                LVTopPillBar("browse", icon: "safari") {
                    LVAddMediaSourceButton(model: model, primary: false)
                    Button { model.router.panel = true } label: { Image(systemName: "sidebar.right").font(.system(size: 22)).frame(width: 48, height: 48) }.accessibilityLabel(Text("explorer_windows"))
                    Menu {
                        NavigationLink("manage_sources", value: AppRoute.settings("sources"))
                        ImportMenu(model: model)
                        Button("refresh") { Task { await model.scanSources() } }
                    } label: { Image(systemName: "ellipsis").frame(width: 40, height: 48) }.accessibilityLabel(Text("more"))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        sourceGroup("storage") {
                            NavigationLink(value: AppRoute.folder(ResourceID.importedSource, "")) { sourceCard("app_library", icon: "rectangle.stack") }
                            NavigationLink(value: AppRoute.trash) { sourceCard("trash", icon: "trash") }
                        }
                        sourceGroup("network_sources") {
                            ForEach(network.sources) { source in
                                NavigationLink { RemoteCatalogView(workspace: network, sourceID: source.id) } label: { sourceCard(source.name, icon: "network", localized: false) }
                            }
                            NavigationLink { NetworkSourceManager(workspace: network) } label: { sourceCard("network_sources", icon: "network") }
                            NavigationLink { TransferPanel(workspace: network, center: network.transfers) } label: { sourceCard("network_transfers", icon: "arrow.up.arrow.down") }
                        }
                        sourceGroup("folders") {
                            ForEach(model.catalog.sources) { source in
                                NavigationLink(value: AppRoute.folder(source.id, "")) { sourceCard(source.name, icon: "folder", localized: false, detail: "source_" + source.availability.rawValue) }
                            }
                            Button { model.authorizing = true } label: { sourceCard("authorize_folder", icon: "folder.badge.plus") }
                            NavigationLink(value: AppRoute.settings("sources")) { sourceCard("manage_sources", icon: "slider.horizontal.3") }
                        }
                    }.padding(12).buttonStyle(.plain)
                }.refreshable { await model.scanSources() }
            }
        }
    }
    private func sourceGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(LocalizedStringKey(title)).font(LVTypography.section).foregroundColor(theme.primary); LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) { content() } }
    }
    private func sourceCard(_ title: String, icon: String, localized: Bool = true, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).font(.system(size: 28)).foregroundColor(theme.primary)
            Text(localized ? NSLocalizedString(title, comment: "") : title).font(LVTypography.body).lineLimit(2)
            if let detail = detail { Text(LocalizedStringKey(detail)).font(.system(size: 12)).foregroundColor(theme.onSurfaceVariant).lineLimit(2) }
            Spacer(minLength: 0)
        }.padding(16).frame(maxWidth: .infinity, minHeight: 120, maxHeight: 120, alignment: .topLeading).foregroundColor(theme.onSurface).background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12))
    }
}
@MainActor struct FolderBrowser: View {
    @ObservedObject var model: AppModel
    let source: UUID
    let directory: String
    private var items: [MediaItem] { model.media.filter { $0.id.sourceID == source && !$0.trashed && (source == ResourceID.importedSource || $0.parent == directory) } }
    var body: some View {
        VStack(spacing: 0) {
            if let status = model.catalog.sources.first(where: { $0.id == source }), status.availability != .available {
                HStack { Text(LocalizedStringKey("source_" + status.availability.rawValue)); Button("reauthorize") { model.replacingSource = source; model.authorizing = true } }.padding()
            }
            MediaCollection(model: model, items: items, context: (try? FolderPreferences.key(source: source, directory: directory)) ?? source.uuidString)
        }.lvPage().navigationTitle(directory.isEmpty ? source == ResourceID.importedSource ? NSLocalizedString("app_library", comment: "") : model.catalog.sources.first(where: { $0.id == source })?.name ?? NSLocalizedString("folders", comment: "") : (directory as NSString).lastPathComponent)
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
    var body: some View {
        NavigationStack {
            LVList {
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
        }
    }
}
