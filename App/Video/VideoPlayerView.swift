import SwiftUI
import AVKit

@MainActor struct PlaybackSurface: UIViewRepresentable {
    let engine: any VideoEngineProtocol
    let scale: VideoScale
    private final class Host: UIView {
        var resized: (() -> Void)?
        private var lastSize = CGSize.zero
        override func layoutSubviews() { super.layoutSubviews(); if bounds.size != lastSize { lastSize = bounds.size; resized?() } }
    }
    func makeUIView(context: Context) -> UIView { let host = Host(); host.backgroundColor = .black; return host }
    func updateUIView(_ host: UIView, context: Context) {
        (host as? Host)?.resized = { [weak engine] in engine?.setScale(scale) }
        engine.setScale(scale)
        if engine.surface.superview !== host {
            host.subviews.forEach { $0.removeFromSuperview() }; let view = engine.surface; view.translatesAutoresizingMaskIntoConstraints = false; host.addSubview(view)
            NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: host.leadingAnchor), view.trailingAnchor.constraint(equalTo: host.trailingAnchor), view.topAnchor.constraint(equalTo: host.topAnchor), view.bottomAnchor.constraint(equalTo: host.bottomAnchor)])
        }
    }
}
@MainActor struct VideoPlayerView: View {
    @ObservedObject var coordinator: PlaybackCoordinator
    @ObservedObject var session: MediaSession
    @ObservedObject var controller: VideoPlayerController
    @State private var importingSubtitle = false
    @State private var pendingSubtitle = false
    @State private var panel: String?
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let engine = session.engine { PlaybackSurface(engine: engine, scale: session.scale).ignoresSafeArea() }
            VideoGestures(session: session, controller: controller, close: coordinator.closeVideo).ignoresSafeArea()
            if let subtitle = session.subtitle {
                VStack { Spacer(); Text(subtitle.text(at: session.position, offset: session.subtitleOffset)).font(.title3.bold()).multilineTextAlignment(.center).foregroundColor(.white).padding(8).background(Color.black.opacity(0.55)).cornerRadius(6).padding(.horizontal, 24).padding(.bottom, controller.hud ? 170 : 32) }.allowsHitTesting(false)
            }
            if controller.hud { controls.transition(.opacity) }
            if session.phase == .preparing { ProgressView().tint(.white).allowsHitTesting(false) }
            if let preview = controller.gesturePreview {
                VStack { Text(PlaybackTime.label(preview)).font(.largeTitle.monospacedDigit()); ProgressView(value: Double(preview), total: Double(max(1, session.relativeDuration))).frame(width: 200) }.padding().background(.ultraThinMaterial).cornerRadius(12).allowsHitTesting(false)
            }
            if let label = controller.gestureLabel { Text(label).font(.title).padding().background(.ultraThinMaterial).cornerRadius(12).allowsHitTesting(false) }
        }.preferredColorScheme(.dark)
            .onAppear { controller.appear(); coordinator.changed() }
            .onDisappear { controller.disappear() }
            .onChange(of: session.engine.map { ObjectIdentifier($0) }) { _ in controller.attachPiP() }
            .sheet(isPresented: $importingSubtitle) { DocumentPicker(folder: false, multiple: false) { urls in importingSubtitle = false; if let url = urls.first { session.importSubtitle(url) } } }
            .lvDialog(isPresented: Binding(get: { panel != nil }, set: { if !$0 { panel = nil } }), kind: .popup, transparent: true, popupAnchor: panel, onDismiss: {
                if pendingSubtitle { pendingSubtitle = false; importingSubtitle = true }
            }) { panelView }
            .lvAlert("error_title", isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })) { Button("ok") { session.notice = nil } } message: { Text(LocalizedStringKey(session.notice ?? "playback_open_failed")) }
    }
    private var controls: some View {
        VStack(spacing: 20) {
            HStack {
                Button(action: coordinator.closeVideo) { Image(systemName: "xmark") }.accessibilityLabel(Text("playback_close"))
                Text(session.current?.item.title ?? "").lineLimit(1); Spacer()
                Button { panel = "queue" } label: { Image(systemName: "list.bullet") }.accessibilityLabel(Text("playback_queue")).lvPopupAnchor("queue")
                Button(action: controller.rotate) { Image(systemName: "rotate.right") }.accessibilityLabel(Text("playback_rotate"))
                Button(action: controller.startPiP) { Image(systemName: "pip.enter") }.accessibilityLabel(Text("playback_pip"))
            }
            Spacer()
            PlaybackStatus(session: session)
            HStack(spacing: 50) {
                Button { session.advance(-1) } label: { Image(systemName: "backward.end.fill") }.disabled(session.queue.neighbor(direction: -1, automatic: false) == nil)
                Button { session.toggle(); controller.showHUD() } label: { Image(systemName: session.playIntent ? "pause.fill" : "play.fill").font(.largeTitle) }
                Button { session.advance(1) } label: { Image(systemName: "forward.end.fill") }.disabled(session.queue.neighbor(direction: 1, automatic: false) == nil)
            }
            PlaybackProgress(session: session)
            HStack {
                PlaybackRateMenu(session: session)
                Menu("playback_scale") { ForEach(VideoScale.allCases, id: \.rawValue) { scale in Button(LocalizedStringKey("playback_scale_" + scale.rawValue)) { session.scale = scale } } }
                Button("playback_tracks") { panel = "tracks" }.lvPopupAnchor("tracks")
                Button("playback_chapters") { panel = "chapters" }.lvPopupAnchor("chapters").disabled(session.engine?.chapters.isEmpty != false)
                PlaybackEngineMenu(session: session)
            }.font(.caption)
        }.padding(20).background(LinearGradient(colors: [.black.opacity(0.8), .clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
    }
    @ViewBuilder private var panelView: some View {
        NavigationStack {
            Group {
                if panel == "queue" { MusicQueueView(session: session) }
                else if panel == "chapters" {
                    LVList { ForEach(session.engine?.chapters ?? []) { chapter in Button { session.seek(max(0, chapter.milliseconds - (session.current?.startMilliseconds ?? 0))); panel = nil } label: { HStack { Text(chapter.title); Spacer(); Text(PlaybackTime.label(chapter.milliseconds)) } } } }.navigationTitle("playback_chapters")
                } else { tracks }
            }.toolbar { ToolbarItem(placement: .confirmationAction) { Button("done") { panel = nil } } }
        }
    }
    private var tracks: some View {
        LVForm {
            Section("playback_audio_tracks") { ForEach(session.engine?.audioTracks ?? []) { track in Button(track.title) { session.engine?.selectAudio(track.id) } } }
            Section("playback_subtitle_tracks") {
                Button("playback_subtitle_off") { session.clearSubtitle() }
                ForEach(session.engine?.subtitleTracks ?? []) { track in Button(track.title) { session.subtitle = nil; session.engine?.selectSubtitle(track.id) } }
                Button("playback_subtitle_import") { pendingSubtitle = true; panel = nil }
                Picker("charset_auto", selection: $session.subtitleCharset) { ForEach(TextCharset.allCases, id: \.rawValue) { Text(LocalizedStringKey($0.label)).tag($0) } }.onChange(of: session.subtitleCharset) { _ in session.reparseSubtitle() }
                Stepper(value: $session.subtitleOffset, in: -3_600_000...3_600_000, step: 100) { Text(String(format: NSLocalizedString("playback_subtitle_offset", comment: ""), Double(session.subtitleOffset) / 1000)) }
            }
        }.navigationTitle("playback_tracks")
    }
}
