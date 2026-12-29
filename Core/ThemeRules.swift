import Foundation

struct RGB: Codable, Equatable {
    let hex: UInt32
    var red: Double { Double((hex >> 16) & 255) / 255 }
    var green: Double { Double((hex >> 8) & 255) / 255 }
    var blue: Double { Double(hex & 255) / 255 }
    func mixed(with other: RGB, amount: Double) -> RGB {
        guard amount.isFinite else { return self }
        let t = min(1, max(0, amount))
        if t == 0 { return self }; if t == 1 { return other }
        // Compose Color.lerp interpolates in Oklab, then returns to sRGB.
        func linear(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        func lab(_ value: RGB) -> (Double, Double, Double) {
            let r = linear(value.red), g = linear(value.green), b = linear(value.blue)
            let l = pow(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b, 1.0 / 3)
            let m = pow(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b, 1.0 / 3)
            let s = pow(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b, 1.0 / 3)
            return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
        }
        let a = lab(self), b = lab(other)
        let lightness = a.0 + (b.0 - a.0) * t, axisA = a.1 + (b.1 - a.1) * t, axisB = a.2 + (b.2 - a.2) * t
        let l = pow(lightness + 0.3963377774 * axisA + 0.2158037573 * axisB, 3)
        let m = pow(lightness - 0.1055613458 * axisA - 0.0638541728 * axisB, 3)
        let s = pow(lightness - 0.0894841775 * axisA - 1.2914855480 * axisB, 3)
        func channel(_ value: Double) -> UInt32 {
            let gamma = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
            return UInt32((min(1, max(0, gamma)) * 255).rounded())
        }
        let r = channel(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s)
        let g = channel(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s)
        let blue = channel(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        return RGB(hex: r << 16 | g << 8 | blue)
    }
    var luminance: Double {
        func linear(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
    var contrastingText: RGB {
        let black = RGB(hex: 0x0A0A0A), white = RGB(hex: 0xFFFFFF)
        func contrast(_ value: RGB) -> Double { (max(luminance, value.luminance) + 0.05) / (min(luminance, value.luminance) + 0.05) }
        return contrast(black) >= contrast(white) ? black : white
    }
}
enum ThemeMode: Int, Codable, CaseIterable { case system = -1, light = 0, dark = 1; var label: String { "theme_\(rawValue)" } }
struct Palette: Equatable {
    let id: Int
    let name: String
    let shades: [RGB]
    init(id: Int, name: String, colors: [UInt32]) { self.id = id; self.name = name; shades = colors.map(RGB.init(hex:)).sorted { $0.luminance < $1.luminance } }
    var label: String { "palette_\(id)" }
    static let charcoalMint = PaletteCatalog.values[21]
    static let glacierMist = PaletteCatalog.values[20]
    static let catalog = PaletteCatalog.values
}
struct ThemeConfiguration: Codable, Equatable {
    var mode: ThemeMode = .system
    var lightPalette = 0
    var darkPalette = 0
    var colorfulDark = true
    var amoled = false
    var defaultBackground = false
}
struct ThemeColors: Equatable {
    var background: RGB
    var foreground: RGB
    var accent: RGB
    var secondary: RGB
    var container: RGB
    var surfaces: [RGB]
}
enum ThemeRules {
    static func selection(_ config: ThemeConfiguration, dark: Bool) -> Int {
        var selected = dark ? (config.darkPalette < 0 ? config.lightPalette : config.darkPalette) : config.lightPalette
        if dark && selected == 1 { selected = 2 }
        return Palette.catalog.contains(where: { $0.id == selected }) ? selected : 0
    }
    static func colors(_ config: ThemeConfiguration, systemDark: Bool) -> ThemeColors {
        let dark = config.mode == .dark || (config.mode == .system && systemDark)
        let id = selection(config, dark: dark)
        if id == 0 { return LVThemePalette.dynamic(config, dark: dark).readerColors }
        let palette = Palette.catalog.first { $0.id == id } ?? (dark ? .glacierMist : .charcoalMint)
        let s = palette.shades
        let shifted = dark && config.colorfulDark
        let surface = dark ? (shifted ? s[1] : s[0]) : s[4]
        let next = dark ? (shifted ? s[2] : s[1]) : s[2]
        var background = surface
        var foreground = dark ? (shifted ? surface.contrastingText : s[4]) : s[0]
        if id == 1 && !dark { foreground = RGB(hex: 0x586E75) }
        if id == 2 && dark { foreground = RGB(hex: 0x93A1A1) }
        if dark && config.amoled && !config.colorfulDark { background = RGB(hex: 0); if id != 2 { foreground = RGB(hex: 0xFFFFFF) } }
        else if config.defaultBackground && !config.colorfulDark { background = RGB(hex: dark ? 0x2A2A2A : 0xFFFFFF); if dark && id != 2 { foreground = RGB(hex: 0xECECEC) } }
        return ThemeColors(background: background, foreground: foreground, accent: dark ? (shifted ? s[4] : s[3]) : s[1], secondary: dark ? (shifted ? s[3] : s[2]) : s[1], container: dark ? (shifted ? s[2] : s[1]) : s[3], surfaces: (dark ? [0.12, 0.25, 0.42, 0.62] : [0.06, 0.12, 0.25, 0.42]).map { surface.mixed(with: next, amount: $0) })
    }
}
