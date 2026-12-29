import SwiftUI
import UIKit

struct LVThemeTokens {
    let palette: LVThemePalette
    var colors: ThemeColors { palette.readerColors }
    var background: Color { palette.background.color }
    var surface: Color { palette.surface.color }
    var surfaceContainerLowest: Color { palette.surfaceContainerLowest.color }
    var surfaceContainerLow: Color { palette.surfaceContainerLow.color }
    var surfaceContainer: Color { palette.surfaceContainer.color }
    var surfaceContainerHigh: Color { palette.surfaceContainerHigh.color }
    var surfaceContainerHighest: Color { palette.surfaceContainerHighest.color }
    var surfaceVariant: Color { palette.surfaceVariant.color }
    var surfaceDim: Color { palette.surfaceDim.color }
    var surfaceBright: Color { palette.surfaceBright.color }
    var primary: Color { palette.primary.color }
    var onPrimary: Color { palette.onPrimary.color }
    var primaryContainer: Color { palette.primaryContainer.color }
    var onPrimaryContainer: Color { palette.onPrimaryContainer.color }
    var secondary: Color { palette.secondary.color }
    var onSecondary: Color { palette.onSecondary.color }
    var secondaryContainer: Color { palette.secondaryContainer.color }
    var onSecondaryContainer: Color { palette.onSecondaryContainer.color }
    var tertiary: Color { palette.tertiary.color }
    var onTertiary: Color { palette.onTertiary.color }
    var tertiaryContainer: Color { palette.tertiaryContainer.color }
    var onTertiaryContainer: Color { palette.onTertiaryContainer.color }
    var onSurface: Color { palette.onSurface.color }
    var onSurfaceVariant: Color { palette.onSurfaceVariant.color }
    var outline: Color { palette.outline.color }
    var outlineVariant: Color { palette.outlineVariant.color }
    var surfaceTint: Color { primary }
    var selectedIcon: Color { palette.selectedIcon.color }
    var foreground: Color { onSurface }
    var accent: Color { primary }
    var container: Color { surfaceContainer }
}
typealias ThemeTokens = LVThemeTokens

enum LVLayout {
    static let searchHeight: CGFloat = 56
    static let searchRadius: CGFloat = 28
    static let searchMargin: CGFloat = 24
    static let navigationHeight: CGFloat = 80
    static let railWidth: CGFloat = 80
    static let railBreakpoint: CGFloat = 600
    static let indicatorWidth: CGFloat = 56
    static let indicatorHeight: CGFloat = 32
    static let cardRadius: CGFloat = 16
}
enum LVTypography {
    static let title = Font.system(size: 22)
    static let body = Font.system(size: 16)
    static let section = Font.system(size: 14, weight: .medium)
    static let label = Font.system(size: 12, weight: .medium)
}

struct LVScreen<Content: View>: View {
    @Environment(\.themeTokens) private var theme
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        ZStack { theme.background.ignoresSafeArea(); content }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar(.hidden, for: .navigationBar)
    }
}
private struct LVPageStyle: ViewModifier {
    @Environment(\.themeTokens) private var theme
    func body(content: Content) -> some View {
        content.background(theme.background.ignoresSafeArea()).foregroundColor(theme.onSurface)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(theme.surface, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}
extension View { func lvPage() -> some View { modifier(LVPageStyle()) } }

// Explicit themed native containers preserve Picker, secure input, move/delete and
// accessibility semantics while replacing every system row and scrolling surface.
struct LVForm<Content: View>: View {
    @Environment(\.themeTokens) private var theme
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        Form { content.listRowBackground(theme.surfaceContainerLow).listRowSeparatorTint(theme.outlineVariant) }
            .scrollContentBackground(.hidden).tint(theme.primary).lvPage()
            .environment(\.defaultMinListRowHeight, 56)
    }
}
struct LVList<Content: View>: View {
    @Environment(\.themeTokens) private var theme
    let root: Bool
    let content: Content
    init(root: Bool = false, @ViewBuilder content: () -> Content) { self.root = root; self.content = content() }
    var body: some View {
        List { content.listRowBackground(theme.surfaceContainerLow).listRowSeparatorTint(theme.outlineVariant) }
            .listStyle(.insetGrouped).scrollContentBackground(.hidden).lvPage()
            .environment(\.defaultMinListRowHeight, 56)
            .toolbar(root ? .hidden : .visible, for: .navigationBar)
    }
}

private struct LVSearchSpacing: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    func body(content: Content) -> some View {
        // Two margin layers match SearchBarScreen's capped outer width. On a
        // 360pt phone this yields a 312pt capsule; tablets cap at 680pt visible.
        let margin: CGFloat = sizeClass == .regular ? 20 : LVLayout.searchMargin / 2
        content.padding(.horizontal, margin).frame(maxWidth: 720)
            .padding(.horizontal, margin).frame(maxWidth: .infinity)
    }
}

struct LVCapsuleSearchBar<Leading: View, Trailing: View>: View {
    let title: String
    @Binding var query: String
    let prompt: String
    let suggestions: [String]
    let submit: () -> Void
    let leading: Leading
    let trailing: Trailing
    @FocusState private var focused: Bool
    @Environment(\.themeTokens) private var theme
    init(_ title: String, query: Binding<String>, prompt: String = "search_local", suggestions: [String] = [], submit: @escaping () -> Void = {}, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; _query = query; self.prompt = prompt; self.suggestions = suggestions; self.submit = submit; self.leading = leading(); self.trailing = trailing()
    }
    var body: some View {
        VStack(spacing: 0) {
          HStack(spacing: 0) {
            leading.frame(width: 48, height: 48)
            TextField("", text: $query, prompt: Text(LocalizedStringKey(focused ? prompt : title)).foregroundColor(theme.onSurfaceVariant))
                .font(LVTypography.body).focused($focused).submitLabel(.search)
                .foregroundColor(theme.onSurface)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { submit(); focused = false }
                .accessibilityLabel(Text(LocalizedStringKey(prompt)))
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .frame(width: 40, height: 48).accessibilityLabel(Text("clear_search"))
            } else if focused {
                Button { focused = false; query = "" } label: { Image(systemName: "xmark") }
                    .frame(width: 40, height: 48).accessibilityLabel(Text("cancel"))
            }
            trailing.frame(width: 48, height: 48)
          }.font(.system(size: 24)).foregroundColor(theme.onSurfaceVariant)
            .padding(.horizontal, 4).frame(height: LVLayout.searchHeight)
          if focused && query.isEmpty && !suggestions.isEmpty {
              ScrollView(.horizontal, showsIndicators: false) {
                  LazyHGrid(rows: Array(repeating: GridItem(.fixed(28), spacing: 4), count: suggestions.count > 4 ? 2 : 1), spacing: 8) {
                      ForEach(Array(suggestions.prefix(8)), id: \.self) { value in
                          Button { query = value; focused = false } label: { Text(value).font(LVTypography.section).padding(.horizontal, 12).frame(height: 28).foregroundColor(theme.onSecondaryContainer).background(theme.secondaryContainer, in: Capsule()) }.buttonStyle(.plain)
                      }
                  }
              }.frame(height: suggestions.count > 4 ? 60 : 28).padding(.horizontal, 12).padding(.bottom, 10)
          }
        }
            .background(theme.surfaceContainer, in: RoundedRectangle(cornerRadius: LVLayout.searchRadius))
            .modifier(LVSearchSpacing()).padding(.vertical, 8)
    }
}
struct LVTopPillBar<Actions: View>: View {
    let title: String
    let icon: String
    let actions: Actions
    @Environment(\.themeTokens) private var theme
    init(_ title: String, icon: String, @ViewBuilder actions: () -> Actions) { self.title = title; self.icon = icon; self.actions = actions() }
    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: icon).font(.system(size: 24)).frame(width: 48, height: 48)
            Text(LocalizedStringKey(title)).font(LVTypography.body); Spacer(minLength: 4)
            actions
        }.padding(.horizontal, 4).frame(height: LVLayout.searchHeight)
            .foregroundColor(theme.onSurfaceVariant).background(theme.surfaceContainer, in: Capsule())
            .modifier(LVSearchSpacing()).padding(.vertical, 8)
    }
}
struct LVTopAppBar: View {
    let title: String
    @Environment(\.themeTokens) private var theme
    var body: some View { HStack { Text(LocalizedStringKey(title)).font(LVTypography.title); Spacer() }.padding(.horizontal, 16).frame(height: 64).background(theme.surface) }
}

@MainActor private struct LVNavigationItem: View {
    let tab: MainTab
    let selected: Bool
    let action: () -> Void
    let longPress: () -> Void
    var rail = false
    @Environment(\.themeTokens) private var theme
    private var icon: String {
        switch tab { case .library: return selected ? "rectangle.stack.fill" : "rectangle.stack"; case .browse: return selected ? "safari.fill" : "safari"; case .history: return "clock.arrow.circlepath"; case .settings: return selected ? "gearshape.fill" : "gearshape" }
    }
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Capsule().fill(selected ? theme.secondaryContainer : .clear).frame(width: 56, height: 32)
                Image(systemName: icon).font(.system(size: 22, weight: .medium)).frame(width: 24, height: 24)
                    .foregroundColor(selected ? theme.selectedIcon : theme.onSurfaceVariant)
            }.frame(width: 56, height: 32)
            Text(LocalizedStringKey(tab.rawValue)).font(LVTypography.label).foregroundColor(selected ? theme.primary : theme.onSurfaceVariant)
        }.padding(.top, rail ? 6 : 12)
            .frame(maxWidth: .infinity, minHeight: rail ? 64 : 80, maxHeight: rail ? 64 : 80, alignment: .top).contentShape(Rectangle())
            .accessibilityElement(children: .combine).accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { LVKeyboard.dismiss(); action() }
            .gesture(LongPressGesture(minimumDuration: 0.5).exclusively(before: TapGesture()).onEnded { result in
                LVKeyboard.dismiss()
                switch result { case .first: longPress(); case .second: action() }
            })
    }
}
@MainActor struct LVNavigationBar: View {
    @ObservedObject var router: AppRouter
    let musicReselect: Bool
    @Environment(\.themeTokens) private var theme
    var body: some View {
        HStack(spacing: 0) {
            ForEach(MainTab.allCases) { tab in
                LVNavigationItem(tab: tab, selected: router.selected == tab,
                    action: { withAnimation(.easeInOut(duration: 0.2)) { router.select(tab, musicReselect: musicReselect) } },
                    longPress: { if tab == .library { router.grouped.toggle() } })
            }
        }.frame(height: LVLayout.navigationHeight).background(theme.surfaceContainer.ignoresSafeArea(edges: .bottom))
    }
}
@MainActor struct LVNavigationRail: View {
    @ObservedObject var router: AppRouter
    let musicReselect: Bool
    let wide: Bool
    @Environment(\.themeTokens) private var theme
    var body: some View {
        VStack(spacing: wide ? 12 : 4) {
            Spacer(minLength: 0)
            ForEach(MainTab.allCases) { tab in
                LVNavigationItem(tab: tab, selected: router.selected == tab,
                    action: { router.select(tab, musicReselect: musicReselect) }, longPress: { if tab == .library { router.grouped.toggle() } }, rail: true)
                    .frame(height: 64)
            }
            Spacer(minLength: 0)
        }.frame(width: LVLayout.railWidth).background(theme.surfaceContainer.ignoresSafeArea())
    }
}
struct LVPrimaryPillButton: View {
    let title: String
    var icon = "plus"
    let action: () -> Void
    @Environment(\.themeTokens) private var theme
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { Image(systemName: icon).font(.system(size: 24)); Text(LocalizedStringKey(title)).font(.system(size: 14, weight: .medium)) }
                .padding(.horizontal, 24).frame(height: 40).foregroundColor(theme.onPrimary).background(theme.primary, in: Capsule())
                .frame(minHeight: 48).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
}
struct LVEmptyState: View {
    let title: String
    let icon: String
    var prominent = false
    @Environment(\.themeTokens) private var theme
    var body: some View {
        VStack(spacing: 16) { Image(systemName: icon).resizable().scaledToFit().frame(width: prominent ? 120 : 64, height: prominent ? 120 : 64).foregroundColor(theme.primary); Text(LocalizedStringKey(title)).font(LVTypography.body).foregroundColor(theme.onSurfaceVariant).multilineTextAlignment(.center) }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
struct LVSectionCard<Content: View>: View {
    let title: String
    let content: Content
    @Environment(\.themeTokens) private var theme
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty { Text(LocalizedStringKey(title)).font(LVTypography.section).foregroundColor(theme.primary).padding(.horizontal, 4) }
            VStack(alignment: .leading, spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}
struct LVSettingsGroupCard<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View { LVSectionCard(title) { content }.font(.system(size: 16, weight: .medium)) }
}
struct LVMediaCard<Cover: View, Detail: View>: View {
    let grid: Bool
    let cover: Cover
    let detail: Detail
    var tablet = false
    init(grid: Bool, tablet: Bool = false, @ViewBuilder cover: () -> Cover, @ViewBuilder detail: () -> Detail) { self.grid = grid; self.tablet = tablet; self.cover = cover(); self.detail = detail() }
    var body: some View {
        Group {
            if grid { VStack(alignment: .leading, spacing: 6) { cover; detail.padding(.horizontal, 6) } }
            else { HStack(spacing: 16) { cover.frame(width: tablet ? 80 : 56, height: tablet ? 80 : 56).clipShape(RoundedRectangle(cornerRadius: 12)); detail; Spacer(minLength: 0) }.padding(.horizontal, 16).padding(.vertical, 8) }
        }
    }
}
struct LVFilterRow<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value
    var history = false
    let label: (Value) -> String
    @Environment(\.themeTokens) private var theme
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { ForEach(values, id: \.self) { value in
                Button { selection = value } label: { Text(LocalizedStringKey(label(value))).font(LVTypography.section).padding(.horizontal, history ? 12 : 16).frame(minHeight: history ? 40 : 36).foregroundColor(selection == value ? theme.onSecondaryContainer : theme.onSurfaceVariant).background(selection == value ? theme.secondaryContainer : history ? theme.surfaceContainer : theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: history ? 12 : 20)) }.buttonStyle(.plain)
            } }.padding(.horizontal, 12).padding(.vertical, 4)
        }
    }
}
struct LVSelectionBar<Content: View>: View {
    let content: Content
    @Environment(\.themeTokens) private var theme
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View { ScrollView(.horizontal, showsIndicators: false) { content.padding(12).frame(minHeight: 48) }.background(theme.surfaceContainerHigh) }
}
struct LVSheetSurface<Content: View>: View {
    let content: Content
    @Environment(\.themeTokens) private var theme
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View { VStack(alignment: .leading, spacing: 12) { content }.padding(20).padding(.bottom, 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(theme.surfaceContainerLow.ignoresSafeArea()).clipShape(RoundedRectangle(cornerRadius: 28)) }
}
struct LVActionSheet<Content: View>: View {
    let title: String
    let cancel: () -> Void
    let content: Content
    init(_ title: String, cancel: @escaping () -> Void, @ViewBuilder content: () -> Content) { self.title = title; self.cancel = cancel; self.content = content() }
    var body: some View { LVSheetSurface { Text(LocalizedStringKey(title)).font(.system(size: 20, weight: .medium)); content; Button("cancel", action: cancel).frame(maxWidth: .infinity, minHeight: 48) }.presentationDetents([.height(320)]) }
}
@MainActor struct LVAddMediaSourceButton: View {
    @ObservedObject var model: AppModel
    var primary = true
    @State private var showing = false
    @State private var pending: Int?
    @State private var network = false
    @Environment(\.themeTokens) private var theme
    var body: some View {
        Group {
            if primary { LVPrimaryPillButton(title: "add_media_source") { showing = true } }
            else { Button { showing = true } label: { Image(systemName: "plus").font(.system(size: 24)).frame(width: 48, height: 48) }.accessibilityLabel(Text("add_media_source")) }
        }.disabled(model.busy || model.store == nil)
            .sheet(isPresented: $showing, onDismiss: {
                let action = pending; pending = nil
                if action == 0 { model.importFolder = false; model.importing = true }
                if action == 1 { model.authorizing = true }
                if action == 2 { network = true }
            }) {
                LVActionSheet("add_media_source", cancel: { showing = false }) {
                    sourceAction("import_files", icon: "doc.badge.plus", action: 0)
                    sourceAction("authorize_folder", icon: "folder.badge.plus", action: 1)
                    sourceAction("network_add_source", icon: "network", action: 2)
                }
            }
            .sheet(isPresented: $network) { NavigationStack { NetworkSourceManager(workspace: model.network).toolbar { ToolbarItem(placement: .cancellationAction) { Button("done") { network = false } } } } }
    }
    private func sourceAction(_ key: String, icon: String, action: Int) -> some View {
        Button { pending = action; showing = false } label: { HStack(spacing: 16) { Image(systemName: icon).font(.system(size: 24)).foregroundColor(theme.primary).frame(width: 24); Text(LocalizedStringKey(key)).font(LVTypography.body); Spacer() }.frame(minHeight: 56).foregroundColor(theme.onSurface) }.buttonStyle(.plain)
    }
}
enum LVAppVersion {
    static var display: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }
}

@MainActor private enum LVKeyboard {
    static func dismiss() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
}
struct LVBusyIndicator: View {
    @Environment(\.themeTokens) private var theme
    var body: some View { ProgressView("loading").padding().background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12)) }
}
