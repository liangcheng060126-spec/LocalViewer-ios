import SwiftUI

@MainActor struct MusicMiniPlayer: View {
    @ObservedObject var coordinator: PlaybackCoordinator
    @ObservedObject var session: MediaSession
    @Environment(\.themeTokens) private var theme
    var reader = false
    private var placement: MiniPlayerState { MiniPlayerRules.readerPlacement(state: coordinator.mini, readerOpen: reader, showInReader: coordinator.preferences.bool("music_show_reader")) }
    var body: some View {
        if session.active, placement != .hidden {
            GeometryReader { geometry in
                HStack(spacing: 12) {
                    if let image = session.artwork { Image(uiImage: image).resizable().scaledToFill().frame(width: 40, height: 40).clipped().cornerRadius(6) }
                    else { Image(systemName: "music.note").frame(width: 40, height: 40) }
                    if placement != .docked { Text(session.tags.title.isEmpty ? session.current?.item.title ?? "" : session.tags.title).font(.subheadline).lineLimit(1); Spacer() }
                    Button { session.toggle() } label: { Image(systemName: session.playIntent ? "pause.fill" : "play.fill") }.frame(width: 48, height: 48).accessibilityLabel(Text(session.playIntent ? "playback_pause" : "playback_play"))
                    if placement != .docked { Button { session.advance(1) } label: { Image(systemName: "forward.end.fill") }.accessibilityLabel(Text("playback_next")); Button { coordinator.closeMusic() } label: { Image(systemName: "xmark") }.accessibilityLabel(Text("playback_close")) }
                }.padding(.horizontal, 10).padding(.vertical, 4).frame(height: 60).background(theme.surfaceContainerHigh).clipShape(RoundedRectangle(cornerRadius: 16)).shadow(radius: reader ? 0 : 3)
                    .frame(maxWidth: placement == .docked ? 120 : .infinity, alignment: .trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .contentShape(Rectangle())
                    .onTapGesture { if placement == .docked { coordinator.mini = .compact } else { coordinator.showMusic = true } }
                    .simultaneousGesture(DragGesture(minimumDistance: 15).onEnded { value in
                        let width = placement == .docked ? 120.0 : geometry.size.width
                        let state = MiniPlayerRules.drag(state: placement, dx: value.translation.width, dy: value.translation.height, width: width)
                        withAnimation(.easeOut(duration: 0.2)) {
                            if state == .hidden { coordinator.closeMusic() }
                            else if state == .expanded { coordinator.showMusic = true; coordinator.mini = .compact }
                            else { coordinator.mini = state }
                        }
                    })
            }.frame(height: 60).padding(.horizontal, 12)
        }
    }
}
