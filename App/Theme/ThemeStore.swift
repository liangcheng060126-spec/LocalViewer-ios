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
private struct ThemeTokensKey: EnvironmentKey {
    static let defaultValue = LVThemeTokens(palette: LVThemePalette.resolve(ThemeConfiguration(), systemDark: false))
}
extension EnvironmentValues { var themeTokens: ThemeTokens { get { self[ThemeTokensKey.self] } set { self[ThemeTokensKey.self] = newValue } } }
@MainActor struct AppTheme: ViewModifier {
    @ObservedObject var theme: ThemeStore
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let tokens = LVThemeTokens(palette: LVThemePalette.resolve(theme.configuration, systemDark: scheme == .dark))
        return content.environment(\.themeTokens, tokens).tint(tokens.accent).foregroundColor(tokens.foreground)
            .background(tokens.background.ignoresSafeArea()).preferredColorScheme(theme.colorScheme)
    }
}
@MainActor struct ThemePicker: View {
    @ObservedObject var theme: ThemeStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.themeTokens) private var tokens
    private var selected: Int { ThemeRules.selection(theme.configuration, dark: theme.configuration.mode == .dark || (theme.configuration.mode == .system && scheme == .dark)) }
    var body: some View {
        LVForm {
            Picker("theme_mode", selection: $theme.configuration.mode) { ForEach(ThemeMode.allCases, id: \.rawValue) { Text(LocalizedStringKey($0.label)).tag($0) } }
            Picker("theme_light_palette", selection: $theme.configuration.lightPalette) { paletteOptions }
            Picker("theme_dark_palette", selection: $theme.configuration.darkPalette) { Text("theme_follow_light").tag(-1); paletteOptions }
            Section("theme_preview") {
                preview(theme.configuration.lightPalette, dark: false)
                preview(ThemeRules.selection(theme.configuration, dark: true), dark: true)
            }
            Toggle("theme_colorful_dark", isOn: Binding(get: { theme.configuration.colorfulDark }, set: { enabled in
                theme.configuration.colorfulDark = enabled
                if enabled { theme.configuration.mode = .dark }
            }))
            Toggle("theme_amoled", isOn: $theme.configuration.amoled).disabled(theme.configuration.colorfulDark)
            Toggle("theme_default_background", isOn: $theme.configuration.defaultBackground).disabled(theme.configuration.colorfulDark)
            ForEach(Palette.catalog, id: \.id) { palette in
                Button {
                    let dark = theme.configuration.mode == .dark || (theme.configuration.mode == .system && scheme == .dark)
                    if dark { theme.configuration.darkPalette = palette.id } else { theme.configuration.lightPalette = palette.id }
                } label: {
                    HStack(spacing: 4) {
                        VStack(alignment: .leading) { Text(LocalizedStringKey(palette.label)); Text(verbatim: "#\(palette.id)").font(.caption) }
                        Spacer(minLength: 4)
                        ForEach(palette.shades.indices, id: \.self) { index in Circle().fill(palette.shades[index].color).frame(width: 22, height: 22) }
                        if selected == palette.id { Image(systemName: "checkmark.circle.fill").foregroundColor(tokens.primary) }
                    }.frame(minHeight: 56).foregroundColor(tokens.onSurface)
                }.buttonStyle(.plain)
            }
        }.scrollContentBackground(.hidden).navigationTitle("appearance")
    }
    private func preview(_ id: Int, dark: Bool) -> some View {
        var config = theme.configuration
        config.mode = dark ? .dark : .light
        let colors = LVThemePalette.resolve(config, systemDark: dark)
        return HStack(spacing: 8) {
            Text(LocalizedStringKey(dark ? "theme_dark_palette" : "theme_light_palette"))
            Text(verbatim: "#\(id)").font(.caption)
            Spacer()
            ForEach([colors.background, colors.surfaceContainer, colors.secondaryContainer, colors.primary].indices, id: \.self) { index in
                Circle().fill([colors.background, colors.surfaceContainer, colors.secondaryContainer, colors.primary][index].color).frame(width: 24, height: 24)
            }
        }.frame(minHeight: 56)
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
