import SwiftUI

@MainActor struct AppShell: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var router: AppRouter
    @ObservedObject private var preferences: ReaderPreferences
    @ObservedObject private var playback: PlaybackCoordinator
    @Environment(\.horizontalSizeClass) private var sizeClass
    init(model: AppModel) { self.model = model; router = model.router; preferences = model.preferences; playback = model.playback }
    var body: some View {
        Group {
            if sizeClass == .regular {
                NavigationSplitView {
                    VStack(spacing: 24) { ForEach(MainTab.allCases) { tab in navigationButton(tab) }; Spacer() }.padding(.top, 24)
                        .navigationSplitViewColumnWidth(min: 80, ideal: 80, max: 80)
                } detail: { stacks }
            } else {
                TabView(selection: Binding(get: { router.selected }, set: { router.select($0, musicReselect: preferences.bool("library_reselect_music")) })) {
                    libraryStack.tag(MainTab.library).tabItem { Label("library", systemImage: MainTab.library.icon) }
                    browseStack.tag(MainTab.browse).tabItem { Label("browse", systemImage: MainTab.browse.icon) }
                    historyStack.tag(MainTab.history).tabItem { Label("history", systemImage: MainTab.history.icon) }
                    settingsStack.tag(MainTab.settings).tabItem { Label("settings", systemImage: MainTab.settings.icon) }
                }.toolbar(.hidden, for: .tabBar)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if showPhoneNavigation {
                            HStack(spacing: 0) { ForEach(MainTab.allCases) { tab in navigationButton(tab).frame(maxWidth: .infinity) } }.padding(.vertical, 4).background(.regularMaterial)
                        }
                    }
            }
        }
        .disabled(model.busy)
        .onChange(of: preferences.persistenceFailed) { failed in if failed { model.errorKey = "error_save"; preferences.persistenceFailed = false } }
        .modifier(AppTheme(theme: model.theme))
        .safeAreaInset(edge: .bottom, spacing: 0) { MusicMiniPlayer(coordinator: playback, session: playback.music) }
        .sheet(isPresented: $playback.showMusic) { MusicPlayerView(model: model, coordinator: playback, session: playback.music).modifier(AppTheme(theme: model.theme)) }
        .fullScreenCover(isPresented: $playback.showVideo, onDismiss: { if !playback.pictureInPictureActive, playback.video.active { playback.closeVideo() } }) { VideoPlayerView(coordinator: playback, session: playback.video, controller: playback.videoController) }
        .sheet(isPresented: $model.importing) { DocumentPicker(folder: model.importFolder) { urls in model.importing = false; model.importURLs(urls) } }
        .sheet(isPresented: $model.authorizing) { DocumentPicker(folder: true, multiple: model.replacingSource == nil) { urls in model.authorizing = false; model.authorize(urls) } }
        .overlay(alignment: .trailing) {
            if router.panel {
                GeometryReader { geometry in
                    let landscape = geometry.size.width > geometry.size.height
                    let fraction: CGFloat = sizeClass == .regular ? (landscape ? 0.4 : 0.5) : (landscape ? 0.5 : 0.85)
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { router.panel = false }
                        ExplorerPanel(model: model, router: router).frame(width: geometry.size.width * fraction, height: geometry.size.height * 0.6).clipShape(RoundedRectangle(cornerRadius: 16)).shadow(radius: 12)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }.modifier(AppTheme(theme: model.theme))
            }
        }
        .sheet(item: $model.preview) { SystemPreview(presentation: $0) }
        .fullScreenCover(item: $model.selectedReader, onDismiss: {
            Task {
                await model.refresh()
                if let id = model.pendingReaderID { model.pendingReaderID = nil; if let next = model.media.first(where: { $0.id == id }) { model.open(next) } }
            }
        }) { presentation in
            if let store = model.store {
                ReaderScreen(book: presentation.book, store: store, preferences: model.preferences, sourceURL: presentation.url, lease: presentation.lease,
                             saveToLibrary: presentation.item.sourceKind == .imported,
                             siblings: siblingPresentations(presentation),
                             didRead: { progress, count in model.didRead(presentation, progress: progress, count: count) },
                             openSibling: { item in model.pendingReaderID = item.id; model.selectedReader = nil })
                    .safeAreaInset(edge: .bottom, spacing: 0) { MusicMiniPlayer(coordinator: playback, session: playback.music, reader: true) }
                    .sheet(isPresented: $playback.showMusic) { MusicPlayerView(model: model, coordinator: playback, session: playback.music) }
                    .modifier(AppTheme(theme: model.theme))
            }
        }
        .overlay { if model.busy { ProgressView("loading").padding().background(.regularMaterial).cornerRadius(12) } }
        .alert("error_title", isPresented: Binding(get: { model.errorKey != nil }, set: { if !$0 { model.errorKey = nil } })) { Button("ok", role: .cancel) { model.errorKey = nil } } message: { Text(LocalizedStringKey(model.errorKey ?? "error_document")) }
    }
    private var showPhoneNavigation: Bool {
        if preferences.bool("navigation_persistent") { return true }
        switch router.selected { case .library: return router.libraryPath.isEmpty; case .browse: return router.browsePath.isEmpty; case .history: return router.historyPath.isEmpty; case .settings: return router.settingsPath.isEmpty }
    }
    @ViewBuilder private var stacks: some View {
        // Keep all four stacks alive while switching the tablet rail.
        ZStack {
            libraryStack.opacity(router.selected == .library ? 1 : 0).allowsHitTesting(router.selected == .library).accessibilityHidden(router.selected != .library)
            browseStack.opacity(router.selected == .browse ? 1 : 0).allowsHitTesting(router.selected == .browse).accessibilityHidden(router.selected != .browse)
            historyStack.opacity(router.selected == .history ? 1 : 0).allowsHitTesting(router.selected == .history).accessibilityHidden(router.selected != .history)
            settingsStack.opacity(router.selected == .settings ? 1 : 0).allowsHitTesting(router.selected == .settings).accessibilityHidden(router.selected != .settings)
        }
    }
    private var libraryStack: some View { NavigationStack(path: $router.libraryPath) { LibraryHome(model: model, router: router).navigationDestination(for: AppRoute.self) { destination($0) } } }
    private var browseStack: some View { NavigationStack(path: $router.browsePath) { BrowseHome(model: model).navigationDestination(for: AppRoute.self) { destination($0) } }.simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in if value.translation.width < -60 && abs(value.translation.height) < 80 { router.panel = true } }) }
    private var historyStack: some View { NavigationStack(path: $router.historyPath) { HistoryHome(model: model, router: router).navigationDestination(for: AppRoute.self) { destination($0) } } }
    private var settingsStack: some View { NavigationStack(path: $router.settingsPath) { LocalSettingsRoot(model: model).navigationDestination(for: AppRoute.self) { destination($0) } } }
    private func navigationButton(_ tab: MainTab) -> some View {
        Button { router.select(tab, musicReselect: preferences.bool("library_reselect_music")) } label: {
            VStack(spacing: 6) { Image(systemName: tab.icon).font(.title2); Text(LocalizedStringKey(tab.rawValue)).font(.caption) }.frame(width: 72, height: 56).background(router.selected == tab ? Color.accentColor.opacity(0.16) : .clear).cornerRadius(16)
        }.buttonStyle(.plain).onLongPressGesture { if tab == .library { router.grouped.toggle() } }
    }
    @ViewBuilder private func destination(_ route: AppRoute) -> some View {
        Group {
            switch route {
            case .folder(let source, let directory): FolderBrowser(model: model, source: source, directory: directory)
            case .series(let id): SeriesDetail(model: model, seriesID: id)
            case .archive(let id): ArchiveBrowser(model: model, resource: id)
            case .trash: MediaCollection(model: model, items: model.media.filter(\.trashed), context: "trash", trash: true).navigationTitle("trash")
            case .settings(let section): LocalSettingsPage(model: model, section: section)
            }
        }.toolbar(.hidden, for: .tabBar)
    }
    private func siblingPresentations(_ current: ReaderPresentation) -> [MediaItem] {
        ComicSeries.grouped(model.media).first { $0.chapters.contains(where: { $0.id == current.id }) }?.chapters ?? []
    }
}
