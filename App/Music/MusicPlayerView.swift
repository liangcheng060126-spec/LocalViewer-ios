import SwiftUI
import AVKit

@MainActor struct AudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView { let view = AVRoutePickerView(); view.prioritizesVideoDevices = false; return view }
    func updateUIView(_ view: AVRoutePickerView, context: Context) { view.tintColor = .label; view.activeTintColor = .systemBlue }
}
@MainActor struct MusicPlayerView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var coordinator: PlaybackCoordinator
    @ObservedObject var session: MediaSession
    @Environment(\.themeTokens) private var theme
    @State private var queue = false
    @State private var saving = false
    @State private var name = ""
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    Group {
                        if let artwork = session.artwork { Image(uiImage: artwork).resizable().scaledToFit() }
                        else { Image(systemName: "music.note").resizable().scaledToFit().padding(70).foregroundColor(theme.onSurfaceVariant).background(theme.surfaceContainerHigh) }
                    }.frame(maxWidth: 340, maxHeight: 340).aspectRatio(1, contentMode: .fit).cornerRadius(16)
                    VStack(spacing: 6) { Text(session.tags.title.isEmpty ? session.current?.item.title ?? "" : session.tags.title).font(.title2.bold()); Text(session.tags.artist).foregroundColor(theme.onSurfaceVariant); Text(session.tags.album).font(.caption).foregroundColor(theme.onSurfaceVariant) }
                    PlaybackStatus(session: session)
                    PlaybackProgress(session: session)
                    HStack(spacing: 40) {
                        Button { session.advance(-1) } label: { Image(systemName: "backward.end.fill") }.disabled(session.queue.neighbor(direction: -1, automatic: false) == nil)
                        Button { session.toggle() } label: { Image(systemName: session.playIntent ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 64)) }
                        Button { session.advance(1) } label: { Image(systemName: "forward.end.fill") }.disabled(session.queue.neighbor(direction: 1, automatic: false) == nil)
                    }.font(.title)
                    HStack(spacing: 24) {
                        Button { session.setShuffle(!session.queue.shuffled) } label: { Image(systemName: "shuffle").foregroundColor(session.queue.shuffled ? .accentColor : .secondary) }.accessibilityLabel(Text("playback_shuffle"))
                        Menu { ForEach(PlaybackRepeat.allCases, id: \.rawValue) { mode in Button(LocalizedStringKey("playback_repeat_" + mode.rawValue)) { session.setRepeat(mode) } } } label: { Image(systemName: session.queue.repeatMode == .one ? "repeat.1" : "repeat").foregroundColor(session.queue.repeatMode == .off ? .secondary : .accentColor) }.accessibilityLabel(Text("playback_repeat"))
                        if let item = session.current?.item { Button { model.favorite([item], value: !model.favorites.contains(item.id)) } label: { Image(systemName: model.favorites.contains(item.id) ? "heart.fill" : "heart") }.accessibilityLabel(Text("favorites")) }
                        Button { queue.toggle() } label: { Image(systemName: "list.bullet") }.accessibilityLabel(Text("playback_queue"))
                        AudioRoutePicker().frame(width: 40, height: 40).accessibilityLabel(Text("playback_output"))
                    }.font(.title2)
                    if queue { MusicQueueView(session: session).frame(height: 240) }
                    HStack { PlaybackRateMenu(session: session); Spacer(); PlaybackEngineMenu(session: session); Spacer(); sleepMenu }
                }.padding(24)
            }.lvPage().navigationTitle("music_library")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("playback_collapse") { coordinator.showMusic = false; coordinator.mini = .compact } }
                    ToolbarItem(placement: .navigationBarTrailing) { Menu { Button("playback_save_playlist") { saving = true }; Button("playback_close", role: .destructive) { coordinator.closeMusic() } } label: { Image(systemName: "ellipsis.circle") } }
                }
                .lvAlert("playback_save_playlist", isPresented: $saving) { TextField("playback_playlist_name", text: $name); Button("save") { coordinator.playlists.save(name: name, entries: session.queue.entries); name = "" }; Button("cancel", role: .cancel) {} }
                .lvAlert("error_title", isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })) { Button("ok") { session.notice = nil } } message: { Text(LocalizedStringKey(session.notice ?? "playback_open_failed")) }
        }
    }
    private var sleepMenu: some View {
        Menu {
            ForEach([5, 10, 15, 30, 45, 60, 90, 120], id: \.self) { minutes in Button(String(format: NSLocalizedString("playback_sleep_minutes", comment: ""), minutes)) { session.startSleep(minutes: minutes) } }
            Button("playback_sleep_default") { session.startSleep(minutes: coordinator.preferences.int("music_sleep_minutes")) }
            if session.sleepTimer.deadline != nil { Button("cancel") { session.cancelSleep() } }
        } label: {
            if session.sleepTimer.deadline != nil { Text(PlaybackTime.label(Int64(session.sleepTimer.remaining(now: ProcessInfo.processInfo.systemUptime) * 1000))) }
            else { Label("playback_sleep", systemImage: "moon.zzz") }
        }
    }
}
@MainActor struct MusicQueueView: View {
    @ObservedObject var session: MediaSession
    @State private var clearing = false
    @Environment(\.themeTokens) private var theme
    var body: some View {
        LVList {
            ForEach(session.queue.entries) { entry in
                Button { session.select(entry.id) } label: {
                    HStack { Image(systemName: entry.id == session.current?.id ? "speaker.wave.2.fill" : "music.note"); VStack(alignment: .leading) { Text(entry.tags.title.isEmpty ? entry.item.title : entry.tags.title); if !entry.tags.artist.isEmpty { Text(entry.tags.artist).font(.caption).foregroundColor(theme.onSurfaceVariant) } }; Spacer(); if entry.startMilliseconds > 0 { Text(PlaybackTime.label(entry.startMilliseconds)).font(.caption) } }
                }.frame(minHeight: 40).buttonStyle(.plain)
            }.onMove { session.move(from: $0, to: $1) }.onDelete { offsets in let ids = offsets.compactMap { session.queue.entries.indices.contains($0) ? session.queue.entries[$0].id : nil }; ids.forEach { session.remove($0) } }
            if session.queue.entries.isEmpty { Text("playback_queue_empty").foregroundColor(theme.onSurfaceVariant) }
            else { Button("playback_clear_queue", role: .destructive) { clearing = true } }
        }.navigationTitle("playback_queue").toolbar { ToolbarItem(placement: .navigationBarTrailing) { EditButton() } }
            .lvConfirmationDialog("playback_clear_queue", isPresented: $clearing, titleVisibility: .visible) { Button("playback_clear_queue", role: .destructive) { session.close() }; Button("cancel", role: .cancel) {} }
    }
}
