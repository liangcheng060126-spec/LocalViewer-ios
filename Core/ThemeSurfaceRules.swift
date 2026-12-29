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
    var onPrimary: RGB { primary.contrastingText }
    var onPrimaryContainer: RGB { primaryContainer.contrastingText }
    var onSecondary: RGB { secondary.contrastingText }
    var onSecondaryContainer: RGB { secondaryContainer.hex == 0xDFE1FA ? RGB(hex: 0x191C32) : secondaryContainer.contrastingText }
    var onTertiary: RGB { tertiary.contrastingText }
    var onTertiaryContainer: RGB { tertiaryContainer.contrastingText }
    var surfaceTint: RGB { primary }
    var selectedIcon: RGB { Self.contrast(primary, secondaryContainer) >= 3 ? primary : onSecondaryContainer }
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
            outline: dark ? m : e, outlineVariant: level(0.90))
        // #0 is a deterministic cross-platform M3 palette, not wallpaper sampling.
        // Stored palette IDs and the 69 Android palettes are never migrated.
        if id == 0 && !shifted {
            if dark {
                result.background = RGB(hex: 0x2A2A2A); result.surface = result.background
                result.surfaceContainerLowest = RGB(hex: 0x1E1E1E)
                result.surfaceContainerLow = RGB(hex: 0x262626); result.surfaceContainer = RGB(hex: 0x303030)
                result.surfaceContainerHigh = RGB(hex: 0x383838); result.surfaceContainerHighest = RGB(hex: 0x424242)
                result.surfaceVariant = result.surfaceContainerHighest; result.surfaceDim = result.surfaceContainerLowest
                result.surfaceBright = RGB(hex: 0x484848); result.onSurface = RGB(hex: 0xECECEC)
                result.onSurfaceVariant = RGB(hex: 0xC8C8C8); result.outline = RGB(hex: 0x9A9A9A); result.outlineVariant = RGB(hex: 0x5C5C5C)
            } else {
                result.background = RGB(hex: 0xF9F8FE); result.surface = result.background
                result.surfaceContainerLowest = RGB(hex: 0xFFFFFF)
                result.surfaceContainerLow = RGB(hex: 0xF3F2F8); result.surfaceContainer = RGB(hex: 0xEEEDF3)
                result.surfaceContainerHigh = RGB(hex: 0xE8E7ED); result.surfaceContainerHighest = RGB(hex: 0xE2E1E7)
                result.surfaceVariant = result.surfaceContainerHighest; result.surfaceDim = RGB(hex: 0xDAD9DF); result.surfaceBright = result.background
                result.primary = RGB(hex: 0x4D5C93); result.primaryContainer = RGB(hex: 0xDFE1FA)
                result.secondary = RGB(hex: 0x595D72); result.secondaryContainer = RGB(hex: 0xDFE1FA)
                result.tertiary = RGB(hex: 0x75546F); result.tertiaryContainer = RGB(hex: 0xFFD7F3)
                result.onSurface = RGB(hex: 0x1C1B21); result.onSurfaceVariant = RGB(hex: 0x47464F)
                result.outline = RGB(hex: 0x777680); result.outlineVariant = RGB(hex: 0xC7C5D0)
            }
        }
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
}
