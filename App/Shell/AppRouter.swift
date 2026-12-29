import Foundation
import Combine

enum MainTab: String, Codable, CaseIterable, Identifiable {
    case library, browse, history, settings
    var id: String { rawValue }
    var icon: String { switch self { case .library: return "books.vertical"; case .browse: return "safari"; case .history: return "clock.arrow.circlepath"; case .settings: return "gearshape" } }
}
enum AppRoute: Hashable, Codable { case folder(UUID, String), series(String), archive(ResourceID), trash, settings(String) }
struct ExplorerWindow: Codable, Identifiable, Equatable { var id = UUID(); var source = ResourceID.importedSource; var directory = "" }
private struct NavigationSnapshot: Codable {
    var selected: MainTab = .library
    var library: [AppRoute] = [], browse: [AppRoute] = [], history: [AppRoute] = [], settings: [AppRoute] = []
    var windows = [ExplorerWindow()]
    var activeWindow: UUID?
    var anchors: [String: ResourceID] = [:]
}
@MainActor final class AppRouter: ObservableObject {
    private let persistence: NavigationPersistence
    @Published var selected: MainTab { didSet { save() } }
    @Published var libraryPath: [AppRoute] { didSet { save() } }
    @Published var browsePath: [AppRoute] { didSet { save() } }
    @Published var historyPath: [AppRoute] { didSet { save() } }
    @Published var settingsPath: [AppRoute] { didSet { save() } }
    @Published var windows: [ExplorerWindow] { didSet { save() } }
    @Published var activeWindow: UUID? { didSet { save() } }
    @Published var panel = false
    @Published var libraryMusic = false
    @Published var libraryVideo = false
    @Published var grouped = false
    @Published var historyTop = 0
    private var anchors: [String: ResourceID]
    init(defaults: UserDefaults = .standard, authorization: HistoryAuthorization) {
        persistence = NavigationPersistence(defaults: defaults, authorization: authorization)
        let state = persistence.read().flatMap { try? JSONDecoder().decode(NavigationSnapshot.self, from: $0) } ?? NavigationSnapshot()
        selected = state.selected; libraryPath = state.library; browsePath = state.browse; historyPath = state.history; settingsPath = state.settings
        let restored = state.windows.isEmpty || Set(state.windows.map(\.id)).count != state.windows.count ? [ExplorerWindow()] : Array(state.windows.prefix(12))
        windows = restored; activeWindow = state.activeWindow.flatMap { id in restored.contains(where: { $0.id == id }) ? id : nil } ?? restored.first?.id; anchors = state.anchors
    }
    private func save() {
        let snapshot = NavigationSnapshot(selected: selected, library: libraryPath, browse: browsePath, history: historyPath, settings: settingsPath, windows: windows, activeWindow: activeWindow, anchors: anchors)
        if let data = try? JSONEncoder().encode(snapshot) { persistence.save(data) }
    }
    func historyPolicyChanged() {
        guard persistence.requiresReset else { return }
        // Reset while the previous generation is still denied; none of the
        // disabled interval's paths or anchors can be serialized on re-enable.
        libraryPath = []; browsePath = []; historyPath = []; settingsPath = []
        windows = [ExplorerWindow()]; activeWindow = windows.first?.id; anchors = [:]
        persistence.resetGeneration()
    }
    func select(_ tab: MainTab, musicReselect: Bool) {
        if selected == tab {
            switch tab {
            case .browse: panel.toggle()
            case .library: if musicReselect { libraryMusic.toggle() } else { libraryVideo.toggle() }
            case .history: historyTop += 1
            case .settings: settingsPath = []
            }
        } else { selected = tab }
    }
    func visit(source: UUID, directory: String) {
        guard (try? ResourceLocation.normalized(directory)) != nil else { return }
        if let index = windows.firstIndex(where: { $0.id == activeWindow }) { windows[index].source = source; windows[index].directory = directory }
        else if windows.count < 12 { let window = ExplorerWindow(source: source, directory: directory); windows.append(window); activeWindow = window.id }
    }
    func duplicateWindow() { guard windows.count < 12 else { return }; let current = windows.first { $0.id == activeWindow } ?? windows[0]; let next = ExplorerWindow(source: current.source, directory: current.directory); windows.append(next); activeWindow = next.id }
    func closeWindow(_ id: UUID) {
        let current = activeWindow == id
        windows.removeAll { $0.id == id }; if windows.isEmpty { windows = [ExplorerWindow()] }
        if current, let next = windows.first { activeWindow = next.id; browsePath = [.folder(next.source, next.directory)] }
    }
    func activate(_ window: ExplorerWindow) {
        if windows.contains(where: { $0.id == window.id }) { activeWindow = window.id }
        else if windows.count < 12 { windows.append(window); activeWindow = window.id }
        else if let index = windows.firstIndex(where: { $0.id == activeWindow }) { windows[index].source = window.source; windows[index].directory = window.directory }
        browsePath = [.folder(window.source, window.directory)]; selected = .browse; panel = false
    }
    func anchor(_ key: String) -> ResourceID? { anchors[key] }
    func setAnchor(_ value: ResourceID, key: String) { guard anchors[key] != value else { return }; anchors[key] = value; save() }
}
