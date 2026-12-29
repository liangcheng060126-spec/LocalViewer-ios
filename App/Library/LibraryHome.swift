import SwiftUI

@MainActor struct LibraryHome: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter
    @ObservedObject private var network: NetworkWorkspace
    @State private var category = 0
    @State private var query = ""
    init(model: AppModel, router: AppRouter) { self.model = model; self.router = router; network = model.network }
    private var candidates: [MediaItem] {
        let allowed = Set(model.catalog.sources.filter(\.libraryRole).map(\.id) + network.sources.map(\.id))
        return model.media.filter { !$0.trashed && !$0.hidden && ($0.sourceKind == .imported || allowed.contains($0.id.sourceID)) }
    }
    private var values: [MediaItem] {
        candidates.filter { item in
            if router.grouped { return item.kind == .directory || item.kind == .gallery }
            if router.libraryMusic { return item.kind == .audio || item.kind == .playlist }
            if router.libraryVideo || category == 1 { return item.kind == .video }
            if category == 2 { return [.pdf, .text, .epub, .ebook, .archive, .gallery].contains(item.kind) }
            return [.image, .gallery, .archive, .pdf, .text, .epub, .ebook].contains(item.kind)
        }
    }
    private var hasSources: Bool { !model.catalog.sources.filter(\.libraryRole).isEmpty || !network.sources.isEmpty }
    private var categoryFilters: some View {
        HStack(spacing: 0) {
            LVFilterRow(values: [0, 1, 2, 3], selection: $category) { ["photos", "videos", "books", "music_library"][$0] }
            Menu {
                Button("directory_grouping") { router.grouped.toggle() }
                NavigationLink("comic_series", value: AppRoute.settings("series"))
            } label: { Image(systemName: "ellipsis").frame(width: 48, height: 48) }.accessibilityLabel(Text("more"))
        }
    }
    var body: some View {
        LVScreen {
            if router.libraryMusic {
                MusicLibrary(model: model, metadata: model.playback.metadata, playlists: model.playback.playlists, header: AnyView(categoryFilters))
            } else {
                MediaCollection(model: model, items: values, context: "library:\(router.libraryMusic):\(router.libraryVideo):\(category):\(router.grouped)", librarySections: true,
                    header: candidates.isEmpty && !hasSources ? nil : AnyView(categoryFilters),
                    emptyLibrary: candidates.isEmpty && !hasSources, externalQuery: $query)
            }
        }
        .onChange(of: category) { value in router.libraryMusic = value == 3; router.libraryVideo = value == 1 }
        .onChange(of: router.libraryMusic) { value in if value { category = 3 } else if category == 3 { category = router.libraryVideo ? 1 : 0 } }
        .onChange(of: router.libraryVideo) { value in if !router.libraryMusic { category = value ? 1 : 0 } }
    }
}
@MainActor struct SeriesDetail: View {
    @ObservedObject var model: AppModel
    let seriesID: String
    private var series: ComicSeries? { ComicSeries.grouped(model.media).first { $0.id == seriesID } }
    var body: some View {
        Group {
            if let series = series {
                VStack {
                    if let writer = series.writer { Text(writer).foregroundColor(.secondary) }
                    if let item = series.resume(history: model.catalog.history) { Button("continue_reading") { model.open(item) }.buttonStyle(.borderedProminent) }
                    MediaCollection(model: model, items: series.chapters, context: "series:" + series.id)
                }.lvPage().navigationTitle(series.title)
            } else { Text("library_empty") }
        }
    }
}
