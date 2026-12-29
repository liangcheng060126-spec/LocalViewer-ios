import SwiftUI

@MainActor struct MusicLibrary: View {
    @ObservedObject var model: AppModel
    @ObservedObject var metadata: MusicArtwork
    @ObservedObject var playlists: MusicPlaylistStore
    var header: AnyView?
    @Environment(\.themeTokens) private var theme
    @State private var category = "songs"
    @State private var musicExpanded = true
    @State private var artistsExpanded = false
    @State private var sort = "title"
    @State private var query = ""
    private var songs: [MediaItem] {
        model.media.filter { item in
            guard item.kind == .audio, !item.trashed, !item.hidden else { return false }
            let tags = metadata.tags[item.id]
            return query.isEmpty || [item.title, tags?.artist ?? "", tags?.album ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
        }.sorted { a, b in
            let lhs = metadata.tags[a.id], rhs = metadata.tags[b.id]
            let first = sort == "artist" ? lhs?.artist : sort == "album" ? lhs?.album : lhs?.title
            let second = sort == "artist" ? rhs?.artist : sort == "album" ? rhs?.album : rhs?.title
            return (first?.isEmpty == false ? first! : a.title).localizedStandardCompare(second?.isEmpty == false ? second! : b.title) == .orderedAscending
        }
    }
    var body: some View {
        LVScreen {
            VStack(spacing: 0) {
                LVCapsuleSearchBar("music_library", query: $query, prompt: "search_library", submit: { model.rememberSearch(query) }) {
                    Menu {
                        Picker("sort", selection: $sort) { Text("music_songs").tag("title"); Text("music_artists").tag("artist"); Text("music_albums").tag("album") }
                        Button("appearance") { model.showThemeSelector() }
                        Button("add_media_source") { model.showAddMediaSources() }
                        Button("photos") { model.router.libraryMusic = false; model.router.libraryVideo = false }
                        Button("videos") { model.router.libraryMusic = false; model.router.libraryVideo = true }
                        Button("music_playlists") { category = "playlists" }
                        Button("favorites") { category = "favorites" }
                    } label: { Image(systemName: "arrow.up.arrow.down") }.accessibilityLabel(Text("sort"))
                } trailing: {
                    Button { Task { await metadata.scan(model) } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel(Text("refresh"))
                }
                if let header = header { header }
                LVList(root: true) {
                    if category == "playlists" { playlistRows }
                    else if category == "albums" || category == "artists" { grouped }
                    else {
                        let values = category == "favorites" ? songs.filter { model.favorites.contains($0.id) } : songs
                        Section {
                            if musicExpanded { ForEach(values) { item in song(item, queue: values) } }
                        } header: {
                            HStack {
                                Button("music_library") { musicExpanded.toggle() }.font(.system(size: 22))
                                Spacer()
                                Button { category = "albums" } label: { Image(systemName: "repeat") }.accessibilityLabel(Text("music_albums"))
                                Button("playback_play_all") { if let item = values.first { model.playback.open(item, siblings: values) } }.disabled(values.isEmpty)
                            }.textCase(nil)
                        }
                        Section {
                            if artistsExpanded {
                                ForEach(Array(Set(values.map { metadata.tags[$0.id]?.artist ?? "" })).sorted(), id: \.self) { artist in
                                    NavigationLink(artist.isEmpty ? NSLocalizedString("playback_unknown_metadata", comment: "") : artist) {
                                        let items = values.filter { (metadata.tags[$0.id]?.artist ?? "") == artist }
                                        LVList { ForEach(items) { item in song(item, queue: items) } }
                                    }
                                }
                            }
                        } header: { Button("music_artists") { artistsExpanded.toggle() }.font(.system(size: 22)).textCase(nil) }
                        if values.isEmpty { LVEmptyState(title: query.isEmpty ? "category_empty" : "search_no_results", icon: "music.note") }
                    }
                }
            }
        }
            .task { await metadata.scan(model) }
            .lvAlert("error_title", isPresented: $playlists.failure) { Button("ok") {} } message: { Text("playback_playlist_failed") }
    }
    private func song(_ item: MediaItem, queue: [MediaItem]) -> some View {
        Button { model.playback.open(item, siblings: queue) } label: {
            HStack { Image(systemName: "music.note"); VStack(alignment: .leading) { Text(metadata.tags[item.id]?.title ?? item.title).foregroundColor(.primary); Text(metadata.tags[item.id]?.artist ?? "").font(.caption).foregroundColor(theme.onSurfaceVariant) }; Spacer(); if model.favorites.contains(item.id) { Image(systemName: "heart.fill") } }
        }.contextMenu { Button("favorites") { model.favorite([item], value: !model.favorites.contains(item.id)) }; Button("playback_append") { model.playback.music.append([.whole(item)]); model.playback.mini = .compact } }
    }
    private var grouped: some View {
        let groups = Dictionary(grouping: songs) { item in
            let tags = metadata.tags[item.id]
            return category == "albums" ? tags?.album ?? "" : tags?.artist ?? ""
        }
        return ForEach(groups.keys.sorted(), id: \.self) { key in
            NavigationLink {
                let values = groups[key] ?? []
                LVList { Button("playback_play_all") { if let item = values.first { model.playback.open(item, siblings: values) } }; ForEach(values) { item in song(item, queue: values) } }.navigationTitle(key.isEmpty ? NSLocalizedString("playback_unknown_metadata", comment: "") : key)
            } label: { HStack { Image(systemName: category == "albums" ? "square.stack" : "person"); Text(key.isEmpty ? NSLocalizedString("playback_unknown_metadata", comment: "") : key); Spacer(); Text(String(groups[key]?.count ?? 0)).foregroundColor(theme.onSurfaceVariant) } }
        }
    }
    @ViewBuilder private var playlistRows: some View {
        ForEach(playlists.values) { playlist in
            Button { model.playback.playSaved(playlist.entries) } label: { Label(playlist.name, systemImage: "music.note.list") }.contextMenu { Button("delete", role: .destructive) { playlists.remove(playlist.id) } }
        }
        ForEach(model.media.filter { $0.kind == .playlist && !$0.trashed && !$0.hidden }) { item in Button { model.open(item) } label: { Label(item.title, systemImage: "doc.text") } }
        if playlists.values.isEmpty, !model.media.contains(where: { $0.kind == .playlist }) { Text("playback_no_playlists").foregroundColor(theme.onSurfaceVariant) }
    }
}
