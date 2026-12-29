import Foundation
import Combine

@MainActor final class ReaderPreferences: ObservableObject {
    static let defaults: [String: Any] = [
        "reader_auto_turn_position": 0, "image_auto_turn_mode": 0, "ebook_auto_turn_mode": 0,
        "reader_double_tap_action": 0, "reader_fast_tap": false, "pref_double_tap_to_zoom": false,
        "pref_press_hold_zoom": 0, "pref_last_press_hold_zoom": 160, "pref_press_hold_zoom_toggle": false,
        "pref_default_reading_mode_key": 4, "pref_dual_page_landscape": true, "pref_landscape_cover_mode": 2,
        "pref_dual_page_gap": false, "pref_webtoon_landscape_mode": 1, "pref_pdf_webtoon_landscape_mode": 2,
        "pref_webtoon_rtl": true, "pref_ebook_charset": 0, "pref_ebook_font_size": 24, "pref_ebook_line_height": 150,
        "browser_grid": false, "browser_grid_cards": false, "browser_ratio": 2, "browser_cell_width": 100, "browser_subtitle": 0,
        "library_reselect_music": true, "navigation_persistent": false,
        "reader_keep_awake": false, "reader_brightness": -1, "reader_temperature": 0, "reader_grayscale": false,
        "reader_contrast": 100, "reader_background": 0, "reader_clock": false, "reader_metadata": false,
        "slideshow_seconds": 5, "slideshow_random": false, "slideshow_loop": false,
        "pref_ebook_font_family": 0, "pref_ebook_paragraph_spacing": 0, "pref_ebook_first_indent": 0,
        "pref_ebook_margin": 20, "pref_ebook_alignment": 0
    ]
    private let store: UserDefaults
    private var modeProgress: ReaderModeProgressStore?
    @Published var persistenceFailed = false
    @Published private(set) var revision = 0
    init(store: UserDefaults = .standard, allowWrites: Bool = true) {
        self.store = store
        guard allowWrites else { store.register(defaults: Self.defaults); return }
        MigrationRules.preferences(store)
        store.register(defaults: Self.defaults)
        do {
            let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            modeProgress = try ReaderModeProgressStore(root: root, defaults: store)
        } catch { persistenceFailed = true }
    }
    func integer(_ key: String) -> Int { store.integer(forKey: key) }
    func reload() throws {
        if let modeProgress = modeProgress { try modeProgress.reload() }
        else {
            let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            modeProgress = try ReaderModeProgressStore(root: root, defaults: store)
        }
        revision += 1
    }
    func snapshotModeProgress() throws -> [String: ReadingProgress] {
        guard let modeProgress = modeProgress else { throw BackupFailure.invalid }; return modeProgress.values
    }
    func has(_ key: String) -> Bool { store.object(forKey: key) != nil }
    func bool(_ key: String) -> Bool { store.bool(forKey: key) }
    func set(_ key: String, _ value: Int) {
        store.set(value, forKey: key)
        if !["reader_auto_turn_position", "image_auto_turn_mode", "ebook_auto_turn_mode"].contains(key) { revision += 1 }
    }
    func set(_ key: String, _ value: Bool) { store.set(value, forKey: key); revision += 1 }
    var position: Double {
        get { ReaderRules.restoredPosition(integer("reader_auto_turn_position")) }
        set { set("reader_auto_turn_position", ReaderRules.savedPosition(newValue)) }
    }
    var layout: ReadingMode { ReadingMode(rawValue: integer("pref_default_reading_mode_key")) ?? .webtoon }
    var textAppearance: TextAppearance {
        TextAppearance(family: integer("pref_ebook_font_family"), paragraphSpacing: integer("pref_ebook_paragraph_spacing"), firstLineIndent: integer("pref_ebook_first_indent"), margin: integer("pref_ebook_margin"), alignment: integer("pref_ebook_alignment"))
    }
    func autoMode(kind: ReaderKind, layout: ReadingMode) -> AutoTurnMode {
        guard let key = ReaderRules.modeMemoryKey(kind: kind) else { return layout.continuous ? .scroll : .page }
        return ReaderRules.mode(saved: integer(key), layout: layout)
    }
    func remember(_ mode: AutoTurnMode, kind: ReaderKind) {
        guard let key = ReaderRules.modeMemoryKey(kind: kind) else { return }
        set(key, mode.rawValue)
    }
    func readingProgress(key: String) -> ReadingProgress? { modeProgress?.values[key] ?? store.data(forKey: key).flatMap { try? JSONDecoder().decode(ReadingProgress.self, from: $0) } }
    func rememberProgress(_ progress: ReadingProgress, key: String) {
        do { guard let modeProgress = modeProgress else { throw BackupFailure.invalid }; try modeProgress.save(progress, key: key) }
        catch { persistenceFailed = true }
    }
}
