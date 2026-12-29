import Foundation

enum BackupPreference: Codable, Equatable {
    case integer(Int), boolean(Bool), string(String), data(Data)
    var value: Any {
        switch self { case .integer(let value): return value; case .boolean(let value): return value; case .string(let value): return value; case .data(let value): return value }
    }
}
enum BackupPreferences {
    static let integers: [String: ClosedRange<Int>] = [
        "reader_auto_turn_position": -10000...10000, "image_auto_turn_mode": 0...2, "ebook_auto_turn_mode": 0...2,
        "reader_double_tap_action": 0...1, "pref_press_hold_zoom": 0...400, "pref_last_press_hold_zoom": 0...400,
        "pref_default_reading_mode_key": 0...10, "pref_landscape_cover_mode": 0...2,
        "pref_webtoon_landscape_mode": 0...2, "pref_pdf_webtoon_landscape_mode": 0...2,
        "pref_ebook_charset": 0...6, "pref_ebook_font_size": 12...48, "pref_ebook_line_height": 100...200,
        "browser_ratio": 0...3, "browser_cell_width": 50...200, "browser_subtitle": 0...3,
        "reader_brightness": -1...100, "reader_temperature": -100...100, "reader_contrast": 0...300,
        "reader_background": 0...10, "slideshow_seconds": 1...3600,
        "pref_ebook_font_family": 0...2, "pref_ebook_paragraph_spacing": 0...40, "pref_ebook_first_indent": 0...4,
        "pref_ebook_margin": 4...64, "pref_ebook_alignment": 0...3,
        "video_hold_rate": 0...800, "video_hold_safe": 0...100, "video_episode_minutes": 1...1440,
        "video_volume": 0...200, "video_completion": 50...100, "video_tone_mapper": 0...1,
        "music_volume": 0...200, "music_sleep_minutes": 0...1440
    ]
    static let booleans = Set([
        "reader_fast_tap", "pref_double_tap_to_zoom", "pref_press_hold_zoom_toggle", "pref_dual_page_landscape",
        "pref_dual_page_gap", "pref_webtoon_rtl", "browser_grid", "library_reselect_music", "navigation_persistent",
        "reader_keep_awake", "reader_grayscale", "reader_clock", "reader_metadata", "slideshow_random", "slideshow_loop",
        "video_resume", "video_background", "video_pip", "music_resume", "music_background", "music_pause_video",
        "music_show_reader", "music_server_artwork", "browser_grid_cards"
    ])
    static func accepts(_ key: String) -> Bool {
        integers[key] != nil || booleans.contains(key) || ["video_engine", "music_engine", "video_episode_swipe", "theme.configuration.v1"].contains(key) || dynamic(key) != nil
    }
    static func dynamic(_ key: String) -> String? {
        for prefix in ["reader_sort_", "reader_descending_", "reader_epub_images_"] {
            if key.hasPrefix(prefix), UUID(uuidString: String(key.dropFirst(prefix.count))) != nil { return prefix }
        }
        return nil
    }
    static func validate(_ values: [String: BackupPreference]) throws {
        guard values.count <= 100_000 else { throw BackupFailure.tooLarge }
        for (key, value) in values {
            guard accepts(key) else { throw BackupFailure.invalid }
            if key == "video_hold_rate" {
                guard case .integer(let number) = value, VideoGestureRules.holdRates.contains(number) else { throw BackupFailure.invalid }
                continue
            }
            if let range = integers[key] { guard case .integer(let number) = value, range.contains(number) else { throw BackupFailure.invalid }; continue }
            if booleans.contains(key) { guard case .boolean = value else { throw BackupFailure.invalid }; continue }
            switch key {
            case "video_engine", "music_engine":
                guard case .string(let text) = value, VideoEngineChoice(rawValue: text) != nil else { throw BackupFailure.invalid }
            case "video_episode_swipe":
                guard case .string(let text) = value, EpisodeSwipeMode(rawValue: text) != nil else { throw BackupFailure.invalid }
            case "theme.configuration.v1":
                guard case .data(let bytes) = value, bytes.count <= 4096 else { throw BackupFailure.invalid }
                let theme = try JSONDecoder().decode(ThemeConfiguration.self, from: bytes)
                guard (0...69).contains(theme.lightPalette), (-1...69).contains(theme.darkPalette) else { throw BackupFailure.invalid }
            default:
                switch dynamic(key) {
                case "reader_sort_": guard case .integer(let number) = value, (0...2).contains(number) else { throw BackupFailure.invalid }
                case "reader_descending_", "reader_epub_images_": guard case .boolean = value else { throw BackupFailure.invalid }
                default: throw BackupFailure.invalid
                }
            }
        }
    }
    static func capture(_ defaults: UserDefaults) throws -> [String: BackupPreference] {
        var values: [String: BackupPreference] = [:]
        for (key, raw) in defaults.dictionaryRepresentation() where accepts(key) {
            if integers[key] != nil || dynamic(key) == "reader_sort_", let number = raw as? NSNumber { values[key] = .integer(number.intValue) }
            else if booleans.contains(key) || ["reader_descending_", "reader_epub_images_"].contains(dynamic(key) ?? ""), let flag = raw as? Bool { values[key] = .boolean(flag) }
            else if let bytes = raw as? Data { values[key] = .data(bytes) }
            else if let text = raw as? String { values[key] = .string(text) }
            else { throw BackupFailure.invalid }
        }
        try validate(values); return values
    }
    static func apply(_ values: [String: BackupPreference], defaults: UserDefaults, replace: Bool) throws {
        try validate(values)
        if replace { for key in defaults.dictionaryRepresentation().keys where accepts(key) { defaults.removeObject(forKey: key) } }
        for (key, value) in values { defaults.set(value.value, forKey: key) }
        if values[ThemePersistence.key] != nil { ThemePersistence.restored(defaults) }
    }
}
