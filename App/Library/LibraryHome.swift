import SwiftUI

@MainActor struct LibraryHome: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter
    @State private var category = 0
    private var values: [MediaItem] {
        let allowed = Set(model.catalog.sources.filter(\.libraryRole).map(\.id))
        return model.media.filter { item in
            guard !item.trashed, !item.hidden, item.sourceKind == .imported || allowed.contains(item.id.sourceID) else { return false }
            if router.grouped { return item.kind == .directory || item.kind == .gallery }
            if router.libraryMusic { return item.kind == .audio || item.kind == .playlist }
            if router.libraryVideo || category == 1 { return item.kind == .video }
            if category == 2 { return [.pdf, .text, .epub, .ebook, .archive, .gallery].contains(item.kind) }
            return [.image, .gallery, .archive, .pdf, .text, .epub, .ebook].contains(item.kind)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("library_category", selection: $category) { Text("photos").tag(0); Text("videos").tag(1); Text("books").tag(2) }.pickerStyle(.segmented)
                Menu {
                    Button(router.libraryMusic ? "library" : "music_library") { router.libraryMusic.toggle() }
                    Button("directory_grouping") { router.grouped.toggle() }
                    NavigationLink("comic_series", value: AppRoute.settings("series"))
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel(Text("more"))
            }.padding(.horizontal, 12).padding(.vertical, 8)
            MediaCollection(model: model, items: values, context: "library:\(router.libraryMusic):\(router.libraryVideo):\(category):\(router.grouped)", librarySections: true)
                .id("library:\(router.libraryMusic):\(router.libraryVideo):\(category):\(router.grouped)")
        }.navigationTitle(router.libraryMusic ? "music_library" : "library")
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
                }.navigationTitle(series.title)
            } else { Text("library_empty") }
        }
    }
}
