import SwiftUI

@MainActor struct HistoryHome: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter
    @State private var category: HistoryCategory = .standard
    @State private var initialized = false
    @State private var expanded = true
    @State private var clear = false
    private var recorded: [MediaItem] {
        let lookup = Dictionary(uniqueKeysWithValues: model.media.map { ($0.id, $0) })
        return model.catalog.history.filter { !$0.directory }.sorted { $0.date > $1.date }.compactMap { entry in
            guard var item = lookup[entry.id] else { return nil }; item.modified = entry.date; return item
        }.filter { !$0.hidden && !$0.trashed }
    }
    var body: some View {
        VStack(spacing: 0) {
            Picker("history_filter", selection: $category) {
                ForEach(HistoryCategory.allCases.filter { category in
                    if category == .opds { return model.network.sources.contains { $0.kind == .opds } }
                    if category == .servers { return model.network.sources.contains { [.plex, .emby, .jellyfin].contains($0.kind) } }
                    return true
                }, id: \.rawValue) { Text(LocalizedStringKey($0.label)).tag($0) }
            }.pickerStyle(.menu)
            DisclosureGroup("directory_history", isExpanded: $expanded) {
                ScrollView(.horizontal) { HStack { ForEach(model.catalog.history.filter(\.directory).prefix(50)) { entry in Button(entry.id.objectID.isEmpty ? NSLocalizedString("app_library", comment: "") : entry.id.objectID) { router.selected = .browse; router.browsePath.append(.folder(entry.id.sourceID, entry.id.objectID)) }.buttonStyle(.bordered) } } }.padding(.vertical, 4)
            }.padding(.horizontal, 12)
            MediaCollection(model: model, items: recorded.filter { HistoryRules.matches($0, category: category, mask: model.catalog.historyPolicy.defaultMask) }, context: "history:\(category.rawValue)", searchItems: recorded).id("history:\(category.rawValue):\(router.historyTop)")
        }.navigationTitle("history")
            .onAppear { if !initialized { category = model.catalog.historyPolicy.defaultCategory; initialized = true } }
            .onChange(of: router.historyTop) { _ in expanded = false }
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("clear_history", role: .destructive) { clear = true }.disabled(model.catalog.history.isEmpty) } }
            .confirmationDialog("clear_history_confirm", isPresented: $clear, titleVisibility: .visible) { Button("clear_history", role: .destructive) { model.clearHistory() }; Button("cancel", role: .cancel) {} }
    }
}
