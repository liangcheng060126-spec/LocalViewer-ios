import Foundation

enum ThemePersistence {
    static let key = "theme.configuration.v1"
    static let migrationKey = "theme.baselineMigration.version"
    static let originKey = "theme.configuration.origin"
    static let legacyDefault = ThemeConfiguration(mode: .system, lightPalette: 22, darkPalette: 21,
                                                   colorfulDark: true, amoled: false, defaultBackground: false)

    static func load(_ defaults: UserDefaults, migrate: Bool) -> ThemeConfiguration {
        guard let raw = defaults.object(forKey: key) else {
            if migrate { defaults.set(1, forKey: migrationKey) }
            return ThemeConfiguration()
        }
        // A damaged or incomplete value must not be replaced by a fallback.
        guard let bytes = raw as? Data,
              let value = try? JSONDecoder().decode(ThemeConfiguration.self, from: bytes) else { return ThemeConfiguration() }
        guard migrate, defaults.integer(forKey: migrationKey) < 1 else { return value }
        let explicit = ["user", "restore"].contains(defaults.string(forKey: originKey) ?? "")
        if value == legacyDefault && !explicit {
            let baseline = ThemeConfiguration()
            if let data = try? JSONEncoder().encode(baseline) {
                defaults.set(data, forKey: key); defaults.set("migration", forKey: originKey)
                defaults.set(1, forKey: migrationKey)
            }
            return baseline
        }
        defaults.set(1, forKey: migrationKey)
        return value
    }
    static func saveUser(_ value: ThemeConfiguration, defaults: UserDefaults) {
        guard let bytes = try? JSONEncoder().encode(value) else { return }
        defaults.set(bytes, forKey: key); defaults.set("user", forKey: originKey)
        defaults.set(1, forKey: migrationKey)
    }
    static func restored(_ defaults: UserDefaults) {
        defaults.set("restore", forKey: originKey); defaults.set(1, forKey: migrationKey)
    }
}

enum ThemeMenuRules {
    static let light = [0, 1] + Array(3...69)
    static let dark = [-1, 0, 2] + Array(3...69)
    static func move(_ config: ThemeConfiguration, systemDark: Bool, delta: Int) -> ThemeConfiguration {
        var result = config
        let night = config.mode == .dark || (config.mode == .system && systemDark)
        let changeLight = !night || config.darkPalette == -1
        let choices = (changeLight ? light : dark).filter { $0 != -1 }
        let current = changeLight ? config.lightPalette : config.darkPalette
        let index = choices.firstIndex(of: current) ?? 0
        let next = choices[((index + delta) % choices.count + choices.count) % choices.count]
        if changeLight { result.lightPalette = next } else { result.darkPalette = next }
        return result
    }
}

// Geometry shared by the iOS renderer and regression tests; no UIKit dependency.
enum LVPresentationRules {
    static let basicRadius: Double = 24
    static let alertRadius: Double = 28
    static let bottomTopRadius: Double = 28
    static let bottomLeftRadius: Double = 0
    static let bottomRightRadius: Double = 0
    static func taskSize(width: Double, height: Double, tablet: Bool) -> (width: Double, height: Double) {
        let landscape = width > height
        if tablet { return (width * (landscape ? 0.4 : 0.5), height * (landscape ? 2 / 3 : 0.5)) }
        return landscape ? (width * 0.5, height) : (min(width, 340) * 0.9, min(height, 480))
    }
    static func readerHeight(width: Double, height: Double, tablet: Bool, photos: Bool, count: Int) -> Double {
        if width > height || (photos && count >= 40) { return height }
        return height * (tablet && !photos ? 0.5 : 0.7)
    }
}
