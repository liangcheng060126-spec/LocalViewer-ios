import SwiftUI
import UIKit

enum LVDialogKind: Equatable { case basic, alert, network, task, bottom, readerSettings, readerPhotos(Int), popup }
private struct LVDialogDismissKey: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues {
    var lvDismiss: () -> Void { get { self[LVDialogDismissKey.self] } set { self[LVDialogDismissKey.self] = newValue } }
}

// No auxiliary UIWindow: all business presentations remain below PrivacyController's
// alert+1 cover. A single active entry is rendered; nested confirmations return to
// their owning editor instead of presenting a second native sheet.
@MainActor final class LVDialogHost: ObservableObject {
    struct Entry: Identifiable {
        let id: UUID
        let kind: LVDialogKind
        let transparent: Bool
        let heightFraction: CGFloat?
        let anchor: String?
        let content: () -> AnyView
        let close: () -> Void
    }
    @Published private(set) var entries: [Entry] = []
    @Published var anchors: [String: CGRect] = [:]
    var current: Entry? { entries.last }
    func present(id: UUID, kind: LVDialogKind, transparent: Bool = false, heightFraction: CGFloat? = nil, anchor: String? = nil,
                 close: @escaping () -> Void, content: @escaping () -> AnyView) {
        entries.removeAll { $0.id == id }
        entries.append(Entry(id: id, kind: kind, transparent: transparent, heightFraction: heightFraction, anchor: anchor, content: content, close: close))
    }
    func dismiss(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let closing = Array(entries[index...]); entries.removeSubrange(index...)
        closing.reversed().forEach { $0.close() }
    }
    func dismissAll() { let closing = entries; entries = []; closing.reversed().forEach { $0.close() } }
}

struct LVTopCorners: Shape {
    var radius: CGFloat = CGFloat(LVPresentationRules.bottomTopRadius)
    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(roundedRect: rect, byRoundingCorners: [.topLeft, .topRight],
                          cornerRadii: CGSize(width: radius, height: radius)).cgPath)
    }
}

@MainActor private struct LVDialogRoot: ViewModifier {
    @ObservedObject var host: LVDialogHost
    @Environment(\.themeTokens) private var theme
    func body(content: Content) -> some View {
        ZStack {
            content.allowsHitTesting(host.current == nil).accessibilityHidden(host.current != nil)
            ForEach(Array(host.entries.enumerated()), id: \.element.id) { index, entry in
                LVDialogFrame(entry: entry, host: host).id(entry.id).zIndex(Double(index + 1))
                    .opacity(host.current?.id == entry.id ? 1 : 0)
                    .allowsHitTesting(host.current?.id == entry.id)
                    .accessibilityHidden(host.current?.id != entry.id)
            }
        }.coordinateSpace(name: "LVDialogSpace").environmentObject(host)
            .onPreferenceChange(LVPopupAnchorsKey.self) { values in if host.anchors != values { host.anchors = values } }
    }
}

@MainActor private struct LVDialogFrame: View {
    let entry: LVDialogHost.Entry
    @ObservedObject var host: LVDialogHost
    @Environment(\.themeTokens) private var theme
    var body: some View {
        GeometryReader { geometry in
            let tablet = UIDevice.current.userInterfaceIdiom == .pad
            let task = LVPresentationRules.taskSize(width: Double(max(0, geometry.size.width - 32)), height: Double(max(0, geometry.size.height - 32)), tablet: tablet)
            let photoCount: Int? = { if case .readerPhotos(let count) = entry.kind { return count }; return nil }()
            let bottom = entry.kind == .bottom || entry.kind == .readerSettings || photoCount != nil
            let taskStyle = entry.kind == .task
            let width = bottom ? (tablet && photoCount != nil ? min(geometry.size.width, max(640, geometry.size.width * 0.9)) : geometry.size.width) : taskStyle ? CGFloat(task.width) : min(560, max(0, geometry.size.width - 48))
            let readerHeight = CGFloat(LVPresentationRules.readerHeight(width: Double(geometry.size.width), height: Double(geometry.size.height), tablet: tablet && entry.kind == .readerSettings, photos: photoCount != nil, count: photoCount ?? 0))
            let height = bottom ? readerHeight : taskStyle ? CGFloat(task.height) : max(0, geometry.size.height - (entry.kind == .network && geometry.size.height < 360 ? 16 : 48))
            let popup = popupFrame(size: geometry.size, width: min(360, width))
            ZStack(alignment: bottom ? .bottom : entry.kind == .popup ? .topLeading : .center) {
                Color.black.opacity(entry.transparent ? 0 : 0.32).ignoresSafeArea()
                    .contentShape(Rectangle()).onTapGesture { if entry.kind != .network { host.dismiss(entry.id) } }
                    .accessibilityHidden(true)
                entry.content()
                    .environment(\.themeTokens, contentTheme(bottom: bottom))
                    .frame(width: entry.kind == .popup ? min(360, width) : width)
                    .frame(maxHeight: height)
                    .frame(height: entry.kind == .popup ? popup.height : nil)
                    .clipShape(LVDialogShape(bottom: bottom, radius: entry.kind == .basic ? 24 : entry.kind == .popup ? 12 : 28))
                    .background {
                        if bottom {
                            // Clip the extending BACKGROUND only. The safe-area part
                            // has square bottom corners and reaches the physical edge.
                            theme.surfaceContainerLow.clipShape(LVTopCorners()).ignoresSafeArea(edges: .bottom)
                        } else {
                            RoundedRectangle(cornerRadius: entry.kind == .basic ? 24 : entry.kind == .popup ? 12 : 28)
                                .fill(entry.kind == .popup ? theme.surfaceContainer : theme.surfaceContainerHigh)
                        }
                    }
                    .shadow(color: .black.opacity(0.18), radius: bottom ? 0 : entry.kind == .popup ? 8 : 3, y: 2)
                    .offset(x: entry.kind == .popup ? popup.minX : 0, y: entry.kind == .popup ? popup.minY : 0)
                    .environment(\.lvDismiss, { host.dismiss(entry.id) })
                    .accessibilityAddTraits(.isModal)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func popupFrame(size: CGSize, width: CGFloat) -> CGRect {
        let anchor = entry.anchor.flatMap { host.anchors[$0] } ?? CGRect(x: size.width - width, y: 0, width: width, height: 0)
        let below = max(0, size.height - anchor.maxY - 8), above = max(0, anchor.minY - 8)
        let height = min(400, max(below, above))
        let x = min(max(8, anchor.midX - width / 2), max(8, size.width - width - 8))
        let y = below >= height ? anchor.maxY + 8 : max(8, anchor.minY - height - 8)
        return CGRect(x: x, y: y, width: width, height: height)
    }
    private func contentTheme(bottom: Bool) -> LVThemeTokens {
        var palette = theme.palette
        palette.background = bottom ? palette.surfaceContainerLow : palette.surfaceContainerHigh
        palette.surface = palette.background
        return LVThemeTokens(palette: palette)
    }
}

private struct LVDialogShape: Shape {
    let bottom: Bool
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(roundedRect: rect, byRoundingCorners: bottom ? [.topLeft, .topRight] : .allCorners,
                          cornerRadii: CGSize(width: radius, height: radius)).cgPath)
    }
}

@MainActor private struct LVDialogPresenter<Dialog: View>: ViewModifier {
    @EnvironmentObject private var host: LVDialogHost
    @Binding var isPresented: Bool
    let kind: LVDialogKind
    let transparent: Bool
    let heightFraction: CGFloat?
    let popupAnchor: String?
    let onDismiss: () -> Void
    let dialog: () -> Dialog
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content.onAppear { if isPresented { present() } }
            .onChange(of: isPresented) { value in if value { present() } else { host.dismiss(id) } }
            .onDisappear { host.dismiss(id) }
    }
    private func present() {
        host.present(id: id, kind: kind, transparent: transparent, heightFraction: heightFraction, anchor: popupAnchor,
                     close: { isPresented = false; onDismiss() }, content: { AnyView(dialog()) })
    }
}

extension View {
    @MainActor func lvDialogRoot(_ host: LVDialogHost) -> some View { modifier(LVDialogRoot(host: host)) }
    @MainActor func lvDialog<Dialog: View>(isPresented: Binding<Bool>, kind: LVDialogKind = .alert,
        transparent: Bool = false, heightFraction: CGFloat? = nil, popupAnchor: String? = nil, onDismiss: @escaping () -> Void = {},
        @ViewBuilder content: @escaping () -> Dialog) -> some View {
        modifier(LVDialogPresenter(isPresented: isPresented, kind: kind, transparent: transparent,
                                  heightFraction: heightFraction, popupAnchor: popupAnchor, onDismiss: onDismiss, dialog: content))
    }
    @MainActor func lvConfirmationDialog<Actions: View>(_ title: String, isPresented: Binding<Bool>,
        titleVisibility: Visibility = .visible, @ViewBuilder actions: @escaping () -> Actions) -> some View {
        lvDialog(isPresented: isPresented) { LVAlertDialog(title: title, actions: actions) { EmptyView() } }
    }
    @MainActor func lvAlert<Actions: View, Message: View>(_ title: String, isPresented: Binding<Bool>,
        @ViewBuilder actions: @escaping () -> Actions, @ViewBuilder message: @escaping () -> Message) -> some View {
        lvDialog(isPresented: isPresented) { LVAlertDialog(title: title, actions: actions, message: message) }
    }
    @MainActor func lvAlert<Actions: View>(_ title: String, isPresented: Binding<Bool>,
        @ViewBuilder actions: @escaping () -> Actions) -> some View {
        lvAlert(title, isPresented: isPresented, actions: actions) { EmptyView() }
    }
}

private struct LVPopupAnchorsKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue(), uniquingKeysWith: { $1 }) }
}
extension View {
    func lvPopupAnchor(_ id: String) -> some View {
        background(GeometryReader { geometry in Color.clear.preference(key: LVPopupAnchorsKey.self, value: [id: geometry.frame(in: .named("LVDialogSpace"))]) })
    }
}

// Dismiss AFTER the action: confirmation actions often need the pending object
// retained until the action has synchronously captured it for its async work.
private struct LVDialogActionStyle: PrimitiveButtonStyle {
    let close: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.trigger(); close() } label: {
            configuration.label.frame(minHeight: 48).frame(maxWidth: .infinity, alignment: .trailing)
        }.buttonStyle(.plain)
    }
}
struct LVAlertDialog<Actions: View, Message: View>: View {
    let title: String
    let actions: Actions
    let message: Message
    @Environment(\.lvDismiss) private var close
    @Environment(\.themeTokens) private var theme
    init(title: String, @ViewBuilder actions: () -> Actions, @ViewBuilder message: () -> Message) {
        self.title = title; self.actions = actions(); self.message = message()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(LocalizedStringKey(title)).font(.system(size: 24)).foregroundColor(theme.onSurface)
            ScrollView { VStack(alignment: .leading, spacing: 8) { message; actions.buttonStyle(LVDialogActionStyle(close: close)) } }
                .frame(maxHeight: 400).foregroundColor(theme.onSurfaceVariant)
        }.padding(24).tint(theme.primary)
    }
}

struct LVBottomSheet<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View { content }
}

struct LVMaterialSwitchStyle: ToggleStyle {
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 16) {
                configuration.label.foregroundColor(theme.onSurface); Spacer(minLength: 8)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? (scheme == .dark ? theme.secondary : theme.primary) : theme.surfaceContainerHighest)
                    Capsule().strokeBorder(configuration.isOn ? Color.clear : theme.outline, lineWidth: 2)
                    Circle().fill(configuration.isOn ? (scheme == .dark ? theme.surfaceContainerLow : theme.onPrimary) : theme.outline)
                        .frame(width: configuration.isOn ? 24 : 16, height: configuration.isOn ? 24 : 16)
                        .padding(configuration.isOn ? 4 : 8)
                }.frame(width: 52, height: 32)
            }.frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0.38)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}
