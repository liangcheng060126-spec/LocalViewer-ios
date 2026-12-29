import SwiftUI

@MainActor struct HistoryHome: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter
    @State private var category: HistoryCategory = .standard
    @State private var initialized = false
    @State private var expanded = true
    @State private var clear = false
    @State private var query = ""
    private var recorded: [MediaItem] {
        let lookup = Dictionary(uniqueKeysWithValues: model.media.map { ($0.id, $0) })
        return model.catalog.history.filter { !$0.directory }.sorted { $0.date > $1.date }.compactMap { entry in
            guard var item = lookup[entry.id] ?? model.galleryHistoryItem(entry.id) else { return nil }; item.modified = entry.date; return item
        }.filter { !$0.hidden && !$0.trashed }
    }
    private var categories: [HistoryCategory] {
        HistoryCategory.displayOrder.filter { category in
            if category == .opds { return model.network.sources.contains { $0.kind == .opds } }
            if category == .servers { return model.network.sources.contains { [.plex, .emby, .jellyfin].contains($0.kind) } }
            return true
        }
    }
    private var filters: some View {
        VStack(spacing: 6) {
            if !model.catalog.history.filter(\.directory).isEmpty {
                DisclosureGroup("directory_history", isExpanded: $expanded) {
                    ScrollView(.horizontal) { LazyHGrid(rows: Array(repeating: GridItem(.fixed(40)), count: model.preferences.bool("browser_grid") ? 1 : 3), spacing: 12) { ForEach(model.catalog.history.filter(\.directory).prefix(50)) { entry in
                        Button(entry.id.objectID.isEmpty ? NSLocalizedString("app_library", comment: "") : entry.id.objectID) { router.selected = .browse; router.browsePath.append(.folder(entry.id.sourceID, entry.id.objectID)) }.buttonStyle(.bordered)
                    } } }.frame(height: model.preferences.bool("browser_grid") ? 48 : 136).padding(.vertical, 4)
                }.padding(.horizontal, 16)
            }
            LVFilterRow(values: categories, selection: $category, history: true) { $0.label }
        }
    }
    var body: some View {
        LVScreen {
            MediaCollection(model: model, items: recorded.filter { HistoryRules.matches($0, category: category, mask: model.catalog.historyPolicy.defaultMask) },
                context: "history:\(category.rawValue)", searchItems: recorded, header: AnyView(filters), externalQuery: $query, clearHistory: { clear = true })
                .id(router.historyTop)
        }
        .onAppear { if !initialized { category = model.catalog.historyPolicy.defaultCategory; initialized = true } }
        .onChange(of: router.historyTop) { _ in expanded = false }
            .lvConfirmationDialog("clear_history_confirm", isPresented: $clear, titleVisibility: .visible) { Button("clear_history", role: .destructive) { model.clearHistory() }; Button("cancel", role: .cancel) {} }
    }
}
