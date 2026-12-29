import SwiftUI

enum PlaybackTime {
    static func label(_ milliseconds: Int64) -> String {
        let seconds = max(0, milliseconds) / 1000
        return seconds >= 3600 ? String(format: "%lld:%02lld:%02lld", seconds / 3600, seconds / 60 % 60, seconds % 60) : String(format: "%lld:%02lld", seconds / 60, seconds % 60)
    }
}
@MainActor struct PlaybackProgress: View {
    @ObservedObject var session: MediaSession
    @State private var dragging = false
    @State private var preview: Double = 0
    var body: some View {
        VStack {
            Slider(value: Binding(get: { dragging ? preview : Double(session.relativePosition) }, set: { preview = $0 }), in: 0...Double(max(1, session.relativeDuration))) { editing in
                dragging = editing
                if editing { preview = Double(session.relativePosition) } else { session.seek(Int64(preview)) }
            }.disabled(session.relativeDuration <= 0).accessibilityLabel(Text("playback_position"))
            HStack { Text(PlaybackTime.label(dragging ? Int64(preview) : session.relativePosition)); Spacer(); Text(PlaybackTime.label(session.relativeDuration)) }.font(.caption.monospacedDigit())
        }
    }
}
@MainActor struct PlaybackStatus: View {
    @ObservedObject var session: MediaSession
    var body: some View {
        if case .failed(let failure) = session.phase {
            VStack { Text(LocalizedStringKey("playback_error_" + failure.rawValue)); Button("retry") { session.play() } }.padding().background(.ultraThinMaterial).cornerRadius(12)
        }
    }
}
@MainActor struct PlaybackRateMenu: View {
    @ObservedObject var session: MediaSession
    var body: some View {
        Menu(String(format: "%.2g×", session.rate)) { ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3], id: \.self) { rate in Button(String(format: "%.2g×", rate)) { session.setRate(Float(rate)) } } }.accessibilityLabel(Text("playback_speed"))
    }
}
@MainActor struct PlaybackEngineMenu: View {
    @ObservedObject var session: MediaSession
    var body: some View {
        Menu(LocalizedStringKey("playback_engine_" + session.engineKind.rawValue)) { ForEach(VideoEngineChoice.allCases, id: \.rawValue) { choice in Button(LocalizedStringKey("playback_engine_" + choice.rawValue)) { session.switchEngine(choice) } } }
    }
}
