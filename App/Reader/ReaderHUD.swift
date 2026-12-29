import SwiftUI
import UIKit

@MainActor final class ReaderDisplayController: ObservableObject {
    private var originalBrightness: CGFloat?
    private var originalIdle: Bool?
    func begin() {
        if originalBrightness == nil { originalBrightness = UIScreen.main.brightness; originalIdle = UIApplication.shared.isIdleTimerDisabled }
    }
    func update(preferences: ReaderPreferences, autoPlaying: Bool) {
        guard originalBrightness != nil, UIApplication.shared.applicationState == .active else { return }
        let brightness = preferences.integer("reader_brightness")
        if brightness >= 0 { UIScreen.main.brightness = CGFloat(min(100, brightness)) / 100 }
        else if let original = originalBrightness { UIScreen.main.brightness = original }
        UIApplication.shared.isIdleTimerDisabled = autoPlaying || preferences.bool("reader_keep_awake")
    }
    func suspend() { if let brightness = originalBrightness { UIScreen.main.brightness = brightness }; if let idle = originalIdle { UIApplication.shared.isIdleTimerDisabled = idle } }
    func end() { suspend(); originalBrightness = nil; originalIdle = nil }
}
@MainActor struct ReaderFilters: View {
    @ObservedObject var preferences: ReaderPreferences
    @Environment(\.themeTokens) private var theme
    var body: some View {
        LVForm {
            Section("reader_display") {
                Toggle("keep_screen_on", isOn: bool("reader_keep_awake"))
                Text("brightness"); Slider(value: Binding<Double>(get: { let saved = preferences.integer("reader_brightness"); return saved < 0 ? Double(UIScreen.main.brightness) * 100.0 : Double(saved) }, set: { (value: Double) in preferences.set("reader_brightness", Int(value)) }), in: 5...100)
                Button("brightness_system") { preferences.set("reader_brightness", -1) }
                Text("color_temperature"); Slider(value: integerSlider("reader_temperature"), in: -100...100)
                Toggle("grayscale", isOn: bool("reader_grayscale"))
                Text("contrast"); Slider(value: integerSlider("reader_contrast"), in: 50...200)
                Picker("reader_background", selection: integer("reader_background")) { Text("theme_-1").tag(0); Text("background_black").tag(1); Text("background_paper").tag(2) }
                Toggle("reader_clock", isOn: bool("reader_clock"))
                Toggle("reader_metadata", isOn: bool("reader_metadata"))
            }
            Section("slideshow") {
                Stepper("\(NSLocalizedString("slideshow_interval", comment: "")): \(preferences.integer("slideshow_seconds"))", value: integer("slideshow_seconds"), in: 1...120)
                Toggle("slideshow_random", isOn: bool("slideshow_random"))
                Toggle("slideshow_loop", isOn: bool("slideshow_loop"))
            }
            Button("reset_reader_display") {
                for key in ["reader_keep_awake", "reader_grayscale", "reader_clock", "reader_metadata", "slideshow_random", "slideshow_loop"] { preferences.set(key, false) }
                preferences.set("reader_temperature", 0); preferences.set("reader_brightness", -1); preferences.set("reader_contrast", 100); preferences.set("reader_background", 0)
            }
        }.scrollContentBackground(.hidden).background(theme.background).navigationTitle("reader_filters")
    }
    private func integer(_ key: String) -> Binding<Int> { Binding(get: { preferences.integer(key) }, set: { preferences.set(key, $0) }) }
    private func integerSlider(_ key: String) -> Binding<Double> { Binding(get: { Double(preferences.integer(key)) }, set: { preferences.set(key, Int($0)) }) }
    private func bool(_ key: String) -> Binding<Bool> { Binding(get: { preferences.bool(key) }, set: { preferences.set(key, $0) }) }
}
@MainActor struct ReaderPhotoGrid: View {
    @ObservedObject var session: ReaderSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themeTokens) private var theme
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 12)]) { ForEach(0..<session.pageCount, id: \.self) { page in
                    Button { session.jump(page); dismiss() } label: { VStack { ReaderThumbnail(session: session, page: page).frame(height: 120).clipped(); Text("\(page + 1)").font(.caption) }.padding(4).background(page == session.page ? theme.secondaryContainer : .clear).cornerRadius(8) }.buttonStyle(.plain).id(page)
                } }.padding(12) }.onAppear { proxy.scrollTo(session.page, anchor: .center) }
            }.lvPage().navigationTitle("page_thumbnails").toolbar { ToolbarItem(placement: .confirmationAction) { Button("done") { dismiss() } } }
        }
    }
}
@MainActor private struct ReaderThumbnail: View {
    @ObservedObject var session: ReaderSession
    let page: Int
    @Environment(\.themeTokens) private var theme
    @State private var image: UIImage?
    @State private var operation: ReaderRequest?
    @State private var failed = false
    var body: some View {
        ZStack {
            theme.surfaceContainerHigh
            if let image = image { Image(uiImage: image).resizable().scaledToFit() }
            else if failed { Image(systemName: "photo").foregroundColor(theme.onSurfaceVariant) }
            else { ProgressView() }
        }.task(id: "\(session.generation):\(session.pageID(page) ?? String(page))") {
            operation?.cancel(); image = nil; failed = false
            operation = session.render(page: page, target: CGSize(width: 180, height: 240), priority: .thumbnail) { result, _ in
                switch result { case .success(let loaded): image = loaded; case .failure: failed = true }
            }
        }.onDisappear { operation?.cancel(); operation = nil }
    }
}
