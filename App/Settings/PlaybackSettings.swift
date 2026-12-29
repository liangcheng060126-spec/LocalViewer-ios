import SwiftUI

@MainActor struct PlaybackSettings: View {
    @Environment(\.themeTokens) private var theme
    @ObservedObject var coordinator: PlaybackCoordinator
    @ObservedObject var preferences: PlaybackPreferences
    var video: Bool
    private var prefix: String { video ? "video_" : "music_" }
    private var session: MediaSession { video ? coordinator.video : coordinator.music }
    var body: some View {
        LVForm {
            Section("playback_engine") {
                Picker("playback_engine", selection: Binding(get: { preferences.engine(video: video) }, set: { session.switchEngine($0) })) {
                    ForEach(VideoEngineChoice.allCases, id: \.rawValue) { Text(LocalizedStringKey("playback_engine_" + $0.rawValue)).tag($0) }
                }
                Text("playback_engine_help").font(.caption).foregroundColor(theme.onSurfaceVariant)
            }
            Section("playback_defaults") {
                Toggle("playback_resume", isOn: bool(prefix + "resume"))
                Toggle("playback_background", isOn: bool(prefix + "background"))
                Stepper(value: Binding(get: { preferences.int(prefix + "volume") }, set: { preferences.set(prefix + "volume", $0); session.volume(Float($0) / 100) }), in: 0...100, step: 5) { Text(String(format: NSLocalizedString("playback_default_volume", comment: ""), preferences.int(prefix + "volume"))) }
                if video {
                    Toggle("playback_pip", isOn: bool("video_pip"))
                    Stepper(value: int("video_completion"), in: 50...100, step: 1) { Text(String(format: NSLocalizedString("playback_completion", comment: ""), preferences.int("video_completion"))) }
                    Picker("playback_tone_mapper", selection: Binding(get: { min(1, max(0, preferences.int("video_tone_mapper"))) }, set: { preferences.set("video_tone_mapper", $0); if session.active { session.switchEngine(preferences.engine(video: true)) } })) { Text("playback_hdr_auto").tag(0); Text("playback_sdr").tag(1) }
                } else {
                    Toggle("playback_pause_video", isOn: bool("music_pause_video"))
                    Toggle("playback_show_reader", isOn: bool("music_show_reader"))
                    Toggle("playback_server_artwork", isOn: bool("music_server_artwork"))
                }
            }
            if video { videoGestures } else { musicTimer }
            Section { Button("playback_reset", role: .destructive) { preferences.reset(video: video); session.volume(1); if session.active { session.switchEngine(.automatic) } } }
        }.navigationTitle(video ? "settings_video" : "settings_music")
    }
    private var videoGestures: some View {
        Section("playback_gestures") {
            Picker("playback_speed", selection: int("video_hold_rate")) { ForEach(VideoGestureRules.holdRates, id: \.self) { percent in Text(String(format: NSLocalizedString("playback_hold_rate", comment: ""), Double(percent) / 100)).tag(percent) } }
            Stepper(value: int("video_hold_safe"), in: 0...40, step: 5) { Text(String(format: NSLocalizedString("playback_hold_safe", comment: ""), preferences.int("video_hold_safe"))) }
            Picker("playback_episode_swipe", selection: string("video_episode_swipe")) { ForEach(EpisodeSwipeMode.allCases, id: \.rawValue) { Text(LocalizedStringKey("playback_swipe_" + $0.rawValue)).tag($0.rawValue) } }
            Stepper(value: int("video_episode_minutes"), in: 1...180) { Text(String(format: NSLocalizedString("playback_episode_limit", comment: ""), preferences.int("video_episode_minutes"))) }
            Text("playback_gesture_help").font(.caption).foregroundColor(theme.onSurfaceVariant)
        }
    }
    private var musicTimer: some View {
        Section("playback_sleep") {
            Stepper(value: int("music_sleep_minutes"), in: 1...1440, step: 5) { Text(String(format: NSLocalizedString("playback_sleep_minutes", comment: ""), preferences.int("music_sleep_minutes"))) }
            Button("playback_sleep_start") { session.startSleep(minutes: preferences.int("music_sleep_minutes")) }.disabled(!session.active)
            Button("playback_sleep_cancel") { session.cancelSleep() }.disabled(session.sleepTimer.deadline == nil)
            Text("playback_route_help").font(.caption).foregroundColor(theme.onSurfaceVariant)
        }
    }
    private func bool(_ key: String) -> Binding<Bool> { Binding(get: { preferences.bool(key) }, set: { preferences.set(key, $0) }) }
    private func int(_ key: String) -> Binding<Int> { Binding(get: { preferences.int(key) }, set: { preferences.set(key, $0) }) }
    private func string(_ key: String) -> Binding<String> { Binding(get: { preferences.string(key) }, set: { preferences.set(key, $0) }) }
}
