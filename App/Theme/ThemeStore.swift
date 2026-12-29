import SwiftUI
import UIKit
import Combine

@MainActor final class ThemeStore: ObservableObject {
    @Published var configuration: ThemeConfiguration { didSet { if !reloading { ThemePersistence.saveUser(configuration, defaults: defaults) } } }
    private var reloading = false
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        configuration = ThemePersistence.load(defaults, migrate: true)
    }
    var colorScheme: ColorScheme? { configuration.mode == .system ? nil : configuration.mode == .dark ? .dark : .light }
    func reload() { reloading = true; defer { reloading = false }; configuration = ThemePersistence.load(defaults, migrate: false) }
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
            .toggleStyle(LVMaterialSwitchStyle())
    }
}
@MainActor struct ThemeSelectorDialog: View {
    @ObservedObject var theme: ThemeStore
    @ObservedObject var preferences: ReaderPreferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.themeTokens) private var tokens
    var body: some View {
        VStack(spacing: 0) {
            Text("appearance").font(.system(size: 22)).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("theme_colorful_dark", isOn: Binding(get: { theme.configuration.colorfulDark }, set: { value in
                        theme.configuration.colorfulDark = value
                        if value { theme.configuration.mode = .dark }
                    }))
                    Toggle("grid_cards", isOn: Binding(get: { preferences.bool("browser_grid_cards") }, set: { preferences.set("browser_grid_cards", $0) }))
                    Text("grid_width").font(.system(size: 16))
                    HStack {
                        Slider(value: Binding(get: { Double(preferences.integer("browser_cell_width")) }, set: { preferences.set("browser_cell_width", Int($0)) }), in: 50...200, step: 10)
                        Text("\(preferences.integer("browser_cell_width"))").monospacedDigit()
                    }
                    paletteMenu("theme_light_palette", selection: $theme.configuration.lightPalette, values: ThemeMenuRules.light)
                    paletteMenu("theme_dark_palette", selection: $theme.configuration.darkPalette, values: ThemeMenuRules.dark)
                    Picker("theme_mode", selection: $theme.configuration.mode) {
                        ForEach(ThemeMode.allCases, id: \.rawValue) { Text(LocalizedStringKey($0.label)).tag($0) }
                    }.pickerStyle(.menu).frame(minHeight: 56)
                }.padding(.horizontal, 16)
            }
            Rectangle().fill(tokens.outlineVariant).frame(height: 1)
            HStack(spacing: 8) {
                Button("nav_zone_prev") { move(-1) }.frame(maxWidth: .infinity, minHeight: 48)
                Button("nav_zone_next") { move(1) }.frame(maxWidth: .infinity, minHeight: 48)
            }.padding(.horizontal, 8).padding(.vertical, 4)
        }.foregroundColor(tokens.onSurface)
    }
    private func move(_ delta: Int) { theme.configuration = ThemeMenuRules.move(theme.configuration, systemDark: scheme == .dark, delta: delta) }
    private func name(_ id: Int) -> String {
        if id == -1 { return NSLocalizedString("theme_follow_light", comment: "") }
        if id == 0 { return "Dynamic" }
        return Palette.catalog.first { $0.id == id }?.name ?? "Dynamic"
    }
    private func paletteMenu(_ title: String, selection: Binding<Int>, values: [Int]) -> some View {
        Menu {
            ForEach(values, id: \.self) { id in
                Button { selection.wrappedValue = id } label: {
                    if id == selection.wrappedValue { Label(name(id), systemImage: "checkmark") }
                    else { Text(verbatim: name(id)) }
                }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey(title)).font(.system(size: 16))
                    Text(name(selection.wrappedValue)).font(.system(size: 14)).foregroundColor(tokens.onSurfaceVariant)
                }
                Spacer(); Image(systemName: "arrowtriangle.down.fill").font(.system(size: 10))
            }.frame(minHeight: 64).foregroundColor(tokens.onSurface).contentShape(Rectangle())
        }
    }
}
