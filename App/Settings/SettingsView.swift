import SwiftUI
import Foundation

@MainActor struct SettingsView: View {
    @ObservedObject var preferences: ReaderPreferences
    var diagnostics: DiagnosticsService?
    var store: LibraryStore?
    @Environment(\.themeTokens) private var theme
    var body: some View {
        LVForm {
            Section("gestures") {
                Picker("double_tap", selection: integer("reader_double_tap_action")) { Text("off").tag(0); Text("zoom").tag(1) }
                Toggle("fast_tap", isOn: boolean("reader_fast_tap"))
                Picker("hold_zoom", selection: integer("pref_press_hold_zoom")) {
                    Text("off").tag(0)
                    ForEach([120, 140, 160, 180, 200], id: \.self) { value in Text(String(format: "%.1f×", Double(value) / 100)).tag(value) }
                }.onChange(of: preferences.integer("pref_press_hold_zoom")) { value in if value > 0 { preferences.set("pref_last_press_hold_zoom", value) } }
                Button("restore_hold_zoom") { preferences.set("pref_press_hold_zoom", preferences.integer("pref_last_press_hold_zoom")) }
                Toggle("hold_zoom_toggle", isOn: boolean("pref_press_hold_zoom_toggle"))
                Text("gesture_help").font(.caption).foregroundColor(theme.onSurfaceVariant)
            }
            Section("pages") {
                Toggle("dual_landscape", isOn: boolean("pref_dual_page_landscape"))
                Picker("cover_mode", selection: integer("pref_landscape_cover_mode")) { Text("automatic").tag(0); Text("cover_single").tag(1); Text("off").tag(2) }
                Toggle("page_gap", isOn: boolean("pref_dual_page_gap"))
                Toggle("strip_rtl", isOn: boolean("pref_webtoon_rtl"))
                Picker("image_landscape", selection: integer("pref_webtoon_landscape_mode")) { Text("horizontal_strip").tag(1); Text("vertical_continuous").tag(2) }
                Picker("pdf_landscape", selection: integer("pref_pdf_webtoon_landscape_mode")) { Text("vertical_continuous").tag(1); Text("dual_pages").tag(2) }
            }
            Section("text_settings") {
                Picker("font_family", selection: integer("pref_ebook_font_family")) { Text("font_system").tag(0); Text("font_serif").tag(1); Text("font_monospace").tag(2) }
                Stepper("\(NSLocalizedString("font_size", comment: "")): \(preferences.integer("pref_ebook_font_size"))", value: integer("pref_ebook_font_size"), in: 12...48)
                Stepper("\(NSLocalizedString("line_height", comment: "")): \(preferences.integer("pref_ebook_line_height"))%", value: integer("pref_ebook_line_height"), in: 100...200, step: 10)
                Picker("charset", selection: integer("pref_ebook_charset")) { ForEach(TextCharset.allCases, id: \.rawValue) { Text(LocalizedStringKey($0.label)).tag($0.rawValue) } }
                Stepper("\(NSLocalizedString("paragraph_spacing", comment: "")): \(preferences.integer("pref_ebook_paragraph_spacing"))", value: integer("pref_ebook_paragraph_spacing"), in: 0...40, step: 2)
                Stepper("\(NSLocalizedString("first_line_indent", comment: "")): \(preferences.integer("pref_ebook_first_indent"))", value: integer("pref_ebook_first_indent"), in: 0...4)
                Stepper("\(NSLocalizedString("text_margin", comment: "")): \(preferences.integer("pref_ebook_margin"))", value: integer("pref_ebook_margin"), in: 4...64, step: 2)
                Picker("text_alignment", selection: integer("pref_ebook_alignment")) { Text("alignment_natural").tag(0); Text("alignment_left").tag(1); Text("alignment_justified").tag(2); Text("alignment_center").tag(3) }
            }
            if let diagnostics = diagnostics, let store = store {
                Section("diagnostics") { NavigationLink("diagnostics") { DiagnosticsView(service: diagnostics, store: store) } }
            }
            Section("about") { LabeledContent("version", value: LVAppVersion.display); Text("rules_baseline").font(.caption); Text("offline_notice").font(.caption) }
        }.scrollContentBackground(.hidden).background(theme.background).navigationTitle("settings")
    }
    private func integer(_ key: String) -> Binding<Int> { Binding(get: { preferences.integer(key) }, set: { preferences.set(key, $0) }) }
    private func boolean(_ key: String) -> Binding<Bool> { Binding(get: { preferences.bool(key) }, set: { preferences.set(key, $0) }) }
}
