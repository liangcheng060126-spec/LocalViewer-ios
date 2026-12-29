import SwiftUI
import UIKit
import Combine

@MainActor final class ThemeStore: ObservableObject {
    @Published var configuration: ThemeConfiguration { didSet { if let data = try? JSONEncoder().encode(configuration) { defaults.set(data, forKey: "theme.configuration.v1") } } }
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        configuration = defaults.data(forKey: "theme.configuration.v1").flatMap { try? JSONDecoder().decode(ThemeConfiguration.self, from: $0) } ?? ThemeConfiguration()
    }
    var colorScheme: ColorScheme? { configuration.mode == .system ? nil : configuration.mode == .dark ? .dark : .light }
    func reload() { configuration = defaults.data(forKey: "theme.configuration.v1").flatMap { try? JSONDecoder().decode(ThemeConfiguration.self, from: $0) } ?? ThemeConfiguration() }
}
extension RGB { var color: Color { Color(red: red, green: green, blue: blue) } }
extension UIColor {
    convenience init(rgb: UInt32) { let value = RGB(hex: rgb); self.init(red: CGFloat(value.red), green: CGFloat(value.green), blue: CGFloat(value.blue), alpha: 1) }
    func rgb(dark: Bool) -> RGB {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        _ = resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func c(_ value: CGFloat) -> UInt32 { UInt32(min(255, max(0, (value * 255).rounded()))) }
        return RGB(hex: c(red) << 16 | c(green) << 8 | c(blue))
    }
}
struct ThemeTokens {
    let colors: ThemeColors
    let dynamic: Bool
    var background: Color { colors.background.color }
    var foreground: Color { colors.foreground.color }
    var accent: Color { colors.accent.color }
    var container: Color { dynamic ? Color(uiColor: .secondarySystemBackground) : colors.surfaces[1].color }
}
private struct ThemeTokensKey: EnvironmentKey {
    static let defaultValue = ThemeTokens(colors: ThemeRules.colors(ThemeConfiguration(), systemDark: false), dynamic: false)
}
extension EnvironmentValues { var themeTokens: ThemeTokens { get { self[ThemeTokensKey.self] } set { self[ThemeTokensKey.self] = newValue } } }
@MainActor struct AppTheme: ViewModifier {
    @ObservedObject var theme: ThemeStore
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let config = theme.configuration
        let dark = config.mode == .dark || (config.mode == .system && scheme == .dark)
        let palette = ThemeRules.selection(config, dark: dark)
        var colors = ThemeRules.colors(config, systemDark: scheme == .dark)
        if palette == 0 {
            let override = !config.colorfulDark && (config.defaultBackground || (dark && config.amoled))
            if !override { colors.background = UIColor.systemBackground.rgb(dark: dark); colors.foreground = UIColor.label.rgb(dark: dark) }
            if !dark { colors.foreground = UIColor.label.rgb(dark: false) }
            colors.accent = UIColor.systemBlue.rgb(dark: dark); colors.secondary = UIColor.systemTeal.rgb(dark: dark)
            colors.container = UIColor.secondarySystemBackground.rgb(dark: dark)
            colors.surfaces = [colors.container, colors.container, UIColor.tertiarySystemBackground.rgb(dark: dark), UIColor.tertiarySystemBackground.rgb(dark: dark)]
        }
        let tokens = ThemeTokens(colors: colors, dynamic: palette == 0)
        return content.environment(\.themeTokens, tokens).tint(tokens.accent).foregroundColor(tokens.foreground)
            .background(tokens.background.ignoresSafeArea()).preferredColorScheme(theme.colorScheme)
    }
}
@MainActor struct ThemePicker: View {
    @ObservedObject var theme: ThemeStore
    var body: some View {
        Form {
            Picker("theme_mode", selection: $theme.configuration.mode) { ForEach(ThemeMode.allCases, id: \.rawValue) { Text(LocalizedStringKey($0.label)).tag($0) } }
            Picker("theme_light_palette", selection: $theme.configuration.lightPalette) { paletteOptions }
            Picker("theme_dark_palette", selection: $theme.configuration.darkPalette) { Text("theme_follow_light").tag(-1); paletteOptions }
            Toggle("theme_colorful_dark", isOn: $theme.configuration.colorfulDark)
            Toggle("theme_amoled", isOn: $theme.configuration.amoled).disabled(theme.configuration.colorfulDark)
            Toggle("theme_default_background", isOn: $theme.configuration.defaultBackground).disabled(theme.configuration.colorfulDark)
            ForEach(Palette.catalog, id: \.id) { palette in
                HStack { Text(LocalizedStringKey(palette.label)); Spacer(); ForEach(palette.shades.indices, id: \.self) { index in Circle().fill(palette.shades[index].color).frame(width: 24, height: 24) } }
            }
        }.scrollContentBackground(.hidden).navigationTitle("appearance")
    }
    @ViewBuilder private var paletteOptions: some View {
        Text("theme_system_palette").tag(0)
        ForEach(Palette.catalog, id: \.id) { palette in
            HStack {
                Text(LocalizedStringKey(palette.label))
                Text(verbatim: "#\(palette.id)")
            }.tag(palette.id)
        }
    }
}
