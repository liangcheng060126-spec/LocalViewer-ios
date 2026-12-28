import SwiftUI

@MainActor struct BrowseHome: View {
    @ObservedObject var model: AppModel
    var body: some View {
        List {
            Section("storage") { NavigationLink("app_library", value: AppRoute.folder(ResourceID.importedSource, "")); NavigationLink("trash", value: AppRoute.trash) }
            Section("network_sources") { NavigationLink("network_sources") { NetworkSourceManager(workspace: model.network) }; NavigationLink("network_transfers") { TransferPanel(workspace: model.network, center: model.network.transfers) } }
            Section("folders") {
                ForEach(model.catalog.sources) { source in
                    NavigationLink(value: AppRoute.folder(source.id, "")) { VStack(alignment: .leading) { Text(source.name); Text(LocalizedStringKey("source_" + source.availability.rawValue)).font(.caption).foregroundColor(source.availability == .available ? .secondary : .orange) } }
                }
                Button("authorize_folder") { model.authorizing = true }
                NavigationLink("manage_sources", value: AppRoute.settings("sources"))
            }
        }.scrollContentBackground(.hidden).navigationTitle("browse").toolbar { ToolbarItemGroup(placement: .navigationBarTrailing) { Button { model.router.panel = true } label: { Image(systemName: "sidebar.right") }.accessibilityLabel(Text("explorer_windows")); ImportMenu(model: model) } }
            .refreshable { await model.scanSources() }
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
        }.navigationTitle(directory.isEmpty ? source == ResourceID.importedSource ? NSLocalizedString("app_library", comment: "") : model.catalog.sources.first(where: { $0.id == source })?.name ?? NSLocalizedString("folders", comment: "") : (directory as NSString).lastPathComponent)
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
    var body: some View {
        NavigationStack {
            List {
                Section("explorer_windows") {
                    ForEach(router.windows) { window in
                        HStack {
                            Button { router.activate(window) } label: { Label(window.directory.isEmpty ? (model.catalog.sources.first(where: { $0.id == window.source })?.name ?? NSLocalizedString("app_library", comment: "")) : window.directory, systemImage: window.id == router.activeWindow ? "checkmark.rectangle" : "rectangle") }
                            Spacer(); Button { router.closeWindow(window.id) } label: { Image(systemName: "xmark.circle") }.buttonStyle(.borderless).accessibilityLabel(Text("close_window"))
                        }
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
