import Foundation

// Platform independent roles: the SwiftUI adapter and XCTest use this same resolver.
// Existing ThemeRules / ThemeColors remain the reader and backup compatibility contract.
struct LVThemePalette: Equatable {
    var background: RGB
    var surface: RGB
    var surfaceContainerLowest: RGB
    var surfaceContainerLow: RGB
    var surfaceContainer: RGB
    var surfaceContainerHigh: RGB
    var surfaceContainerHighest: RGB
    var surfaceVariant: RGB
    var surfaceDim: RGB
    var surfaceBright: RGB
    var primary: RGB
    var primaryContainer: RGB
    var secondary: RGB
    var secondaryContainer: RGB
    var tertiary: RGB
    var tertiaryContainer: RGB
    var onSurface: RGB
    var onSurfaceVariant: RGB
    var outline: RGB
    var outlineVariant: RGB
    var inverseSurface: RGB
    var inverseOnSurface: RGB
    var inversePrimary: RGB
    var isDark: Bool
    var isDynamic = false
    var onPrimary: RGB { primary.contrastingText }
    var onPrimaryContainer: RGB { primaryContainer.contrastingText }
    var onSecondary: RGB { secondary.contrastingText }
    var secondaryContainerForeground: RGB?
    var onSecondaryContainer: RGB { secondaryContainerForeground ?? secondaryContainer.contrastingText }
    var onTertiary: RGB { tertiary.contrastingText }
    var onTertiaryContainer: RGB { tertiaryContainer.contrastingText }
    var surfaceTint: RGB { primary }
    var error: RGB { RGB(hex: isDark ? 0xFFB4AB : 0xBA1A1A) }
    var onError: RGB { RGB(hex: isDark ? 0x690005 : 0xFFFFFF) }
    var selectedIcon: RGB { primary }
    var readerColors: ThemeColors {
        ThemeColors(background: background, foreground: onSurface, accent: primary, secondary: secondary,
                    container: primaryContainer, surfaces: [surfaceContainerLow, surfaceContainer, surfaceContainerHigh, surfaceContainerHighest])
    }
    static func contrast(_ a: RGB, _ b: RGB) -> Double {
        (max(a.luminance, b.luminance) + 0.05) / (min(a.luminance, b.luminance) + 0.05)
    }
    static func resolve(_ config: ThemeConfiguration, systemDark: Bool) -> LVThemePalette {
        let dark = config.mode == .dark || (config.mode == .system && systemDark)
        let id = ThemeRules.selection(config, dark: dark)
        if id == 0 { return dynamic(config, dark: dark) }
        let legacy = ThemeRules.colors(config, systemDark: systemDark)
        let palette = Palette.catalog.first { $0.id == id } ?? (dark ? .glacierMist : .charcoalMint)
        let s = palette.shades
        let shifted = dark && config.colorfulDark
        let d = s[shifted ? 1 : 0], e = s[shifted ? 2 : 1], m = s[shifted ? 3 : 2], p = s[shifted ? 4 : 3], l = s[4]
        let base = dark ? d : l, toward = dark ? e : m
        func level(_ amount: Double) -> RGB { base.mixed(with: toward, amount: amount) }
        var result = LVThemePalette(background: base, surface: base, surfaceContainerLowest: base,
            surfaceContainerLow: level(dark ? 0.12 : 0.06), surfaceContainer: level(dark ? 0.25 : 0.12),
            surfaceContainerHigh: level(dark ? 0.42 : 0.25), surfaceContainerHighest: level(dark ? 0.62 : 0.42),
            surfaceVariant: level(dark ? 0.55 : 0.42), surfaceDim: dark ? d : level(0.25), surfaceBright: dark ? level(0.90) : l,
            primary: dark ? p : e, primaryContainer: dark ? e : p, secondary: dark ? m : e,
            secondaryContainer: dark ? e.mixed(with: m, amount: 0.25) : p.mixed(with: m, amount: 0.20),
            tertiary: dark ? l : d, tertiaryContainer: dark ? e.mixed(with: m, amount: 0.50) : p.mixed(with: m, amount: 0.35),
            onSurface: legacy.foreground, onSurfaceVariant: dark ? (shifted ? d.contrastingText : l) : d,
            outline: dark ? m : e, outlineVariant: level(0.90),
            inverseSurface: dark ? l : d, inverseOnSurface: dark ? d : l, inversePrimary: dark ? e : p, isDark: dark)
        if !config.colorfulDark && (config.defaultBackground || (dark && config.amoled)) {
            result.background = RGB(hex: dark ? (config.amoled ? 0 : 0x2A2A2A) : 0xFFFFFF)
            result.surface = result.background; result.surfaceContainerLowest = result.background
            result.onSurface = legacy.foreground
        }
        // Solarized foreground exceptions take precedence over generic contrast.
        if id == 1 && !dark { result.onSurface = RGB(hex: 0x586E75); result.onSurfaceVariant = result.onSurface }
        if id == 2 && dark { result.onSurface = RGB(hex: 0x93A1A1); result.onSurfaceVariant = result.onSurface }
        return result
    }
    // Deterministic OnePlus screenshot baseline. Dynamic never enters five-shade
    // shifting, including when colorfulDark is enabled. Dark accents use the
    // paired M3 indigo baseline until an original-device sample is available.
    static func dynamic(_ config: ThemeConfiguration, dark: Bool) -> LVThemePalette {
        func rgb(_ light: UInt32, _ night: UInt32) -> RGB { RGB(hex: dark ? night : light) }
        var result = LVThemePalette(
            background: rgb(0xF9F8FE, 0x2A2A2A), surface: rgb(0xF9F8FE, 0x2A2A2A),
            surfaceContainerLowest: rgb(0xFFFFFF, 0x1E1E1E), surfaceContainerLow: rgb(0xF3F2F8, 0x262626),
            surfaceContainer: rgb(0xEEEDF3, 0x303030), surfaceContainerHigh: rgb(0xE8E7ED, 0x383838),
            surfaceContainerHighest: rgb(0xE2E1E7, 0x424242), surfaceVariant: rgb(0xE2E1E7, 0x3A3A3A),
            surfaceDim: rgb(0xDAD9DF, 0x222222), surfaceBright: rgb(0xF9F8FE, 0x3C3C3C),
            primary: rgb(0x4D5C93, 0xB8C4FF), primaryContainer: rgb(0xDFE1FA, 0x35447A),
            secondary: rgb(0x595D72, 0xC2C5DD), secondaryContainer: rgb(0xDFE1FA, 0x424659),
            tertiary: rgb(0x75546F, 0xE4BADA), tertiaryContainer: rgb(0xFFD7F3, 0x5B3D57),
            onSurface: rgb(0x1C1B21, 0xECECEC), onSurfaceVariant: rgb(0x47464F, 0xC8C8C8),
            outline: rgb(0x777680, 0x9A9A9A), outlineVariant: rgb(0xC7C5D0, 0x5C5C5C),
            inverseSurface: rgb(0x313036, 0xE5E1E9), inverseOnSurface: rgb(0xF3F0F7, 0x313036),
            inversePrimary: rgb(0xB8C4FF, 0x4D5C93), isDark: dark, isDynamic: true,
            secondaryContainerForeground: rgb(0x191C32, 0xDFE1FA))
        if !config.colorfulDark && (config.defaultBackground || (dark && config.amoled)) {
            result.background = RGB(hex: dark ? (config.amoled ? 0 : 0x2A2A2A) : 0xFFFFFF)
            result.surface = result.background; result.surfaceContainerLowest = result.background
            if dark && config.amoled { result.onSurface = RGB(hex: 0xFFFFFF) }
        }
        return result
    }

}
