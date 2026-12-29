import SwiftUI
import UIKit
import Combine

@MainActor struct ReaderScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.themeTokens) private var theme
    @StateObject private var session: ReaderSession
    @StateObject private var driver: AutoTurnDriver
    @ObservedObject private var preferences: ReaderPreferences
    @State private var showSettings = false
    @State private var showThumbnails = false
    @State private var showFilters = false
    @State private var slideshowTask: Task<Void, Never>?
    @State private var slideshow = SlideshowMachine()
    @State private var pageExport: ExportPackage?
    @State private var showMetadata = false
    @State private var metadata: [String: String] = [:]
    @State private var pdfPassword = ""
    @State private var actionRequest: ReaderRequest?
    @State private var exportTask: Task<Void, Never>?
    @StateObject private var display = ReaderDisplayController()
    private let siblings: [MediaItem]
    private let didRead: ((ReadingProgress, Int) -> Void)?
    private let openSibling: ((MediaItem) -> Void)?
    init(book: Book, store: LibraryStore, preferences: ReaderPreferences, sourceURL: URL? = nil, lease: FilesLease? = nil, input: ReaderInput? = nil, galleryCommit: ((ReadingProgress, Int, Int) async -> Void)? = nil, galleryEnd: (() async -> Void)? = nil, historyPermitted: @escaping () -> Bool = { true }, saveToLibrary: Bool = true, siblings: [MediaItem] = [], didRead: ((ReadingProgress, Int) -> Void)? = nil, openSibling: ((MediaItem) -> Void)? = nil) {
        let session = ReaderSession(book: book, store: store, preferences: preferences, sourceURL: sourceURL, lease: lease, saveToLibrary: saveToLibrary, input: input, galleryCommit: galleryCommit, galleryEnd: galleryEnd, historyPermitted: historyPermitted)
        _session = StateObject(wrappedValue: session); _driver = StateObject(wrappedValue: AutoTurnDriver(session: session))
        self.preferences = preferences
        self.siblings = siblings; self.didRead = didRead; self.openSibling = openSibling
    }
    private var readerContent: some View {
        ZStack {
            ReaderCanvas(session: session, driver: driver)
                .saturation(preferences.bool("reader_grayscale") ? 0 : 1)
                .contrast(Double(preferences.integer("reader_contrast")) / 100)
            if preferences.integer("reader_temperature") != 0 {
                (preferences.integer("reader_temperature") > 0 ? Color.orange : Color.blue).opacity(Double(abs(min(100, max(-100, preferences.integer("reader_temperature"))))) / 500).blendMode(.multiply).allowsHitTesting(false)
            }
            if preferences.bool("reader_clock") || preferences.bool("reader_metadata") {
                VStack { Spacer(); HStack {
                    if preferences.bool("reader_clock") { TimelineView(.periodic(from: .now, by: 60)) { context in Text(context.date, style: .time) } }
                    Spacer()
                    if preferences.bool("reader_metadata") { Text(session.book.sourceName).lineLimit(1) }
                }.font(.caption2).padding(8).background(.ultraThinMaterial) }.allowsHitTesting(false)
            }
            if !session.ready {
                if let error = session.errorKey {
                    VStack(spacing: 20) {
                        Text(LocalizedStringKey(error))
                        if error == "error_encrypted" && session.book.kind == .pdf {
                            SecureField("pdf_password", text: $pdfPassword).textFieldStyle(.roundedBorder).onSubmit { session.unlockPDF(pdfPassword); pdfPassword = "" }
                            Button("pdf_unlock") { session.unlockPDF(pdfPassword); pdfPassword = "" }
                        }
                        Button("retry") { session.reload() }
                        if session.isEPUB { Button(session.epubImages ? "epub_body_mode" : "epub_image_mode") { session.toggleEPUBMode() } }
                        if session.book.kind == .text { Button("charset_auto_retry") { session.reload(charset: .automatic) } }
                        Button("back") { dismiss() }
                    }.padding().background(theme.surfaceContainer)
                }
                else { ProgressView("loading") }
            }
            if session.menuVisible { controls }
            if driver.active { SpeedPanel(driver: driver, session: session) }
        }
    }
    var body: some View {
        readerContent.background(Color(uiColor: session.readerBackground))
            .onAppear { session.setTheme(theme.colors); driver.attach(); session.begin(); display.begin(); display.update(preferences: preferences, autoPlaying: driver.active || slideshow.active) }
            .onDisappear { actionRequest?.cancel(); exportTask?.cancel(); stopSlideshow(); session.end(); display.end(); if session.ready { didRead?(session.progress, session.pageCount) } }
            .onChange(of: scenePhase) { if $0 != .active { stopSlideshow(); driver.stop(); session.flush(); display.suspend() } else { display.update(preferences: preferences, autoPlaying: driver.active || slideshow.active) } }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in stopSlideshow(); driver.stop(); session.flush() }
            .onChange(of: preferences.revision) { _ in session.preferencesChanged(); display.update(preferences: preferences, autoPlaying: driver.active || slideshow.active) }
            .onChange(of: theme.colors) { colors in session.setTheme(colors) }
            .onChange(of: session.interactionGeneration) { _ in stopSlideshow() }
            .onChange(of: session.showContents) { visible in if visible { stopSlideshow() } }
            .onChange(of: showSettings) { visible in if visible { stopSlideshow() } }
            .onChange(of: driver.active) { active in if active { stopSlideshow() }; display.update(preferences: preferences, autoPlaying: active || slideshow.active) }
            .lvDialog(isPresented: $session.showContents, kind: .bottom, transparent: true) { ContentsView(session: session) }
            .lvDialog(isPresented: $showSettings, kind: .readerSettings, transparent: true) { NavigationStack { SettingsView(preferences: preferences, diagnostics: nil, store: nil) } }
            .lvDialog(isPresented: $showThumbnails, kind: .readerPhotos(session.pageCount), transparent: true) { ReaderPhotoGrid(session: session) }
            .lvDialog(isPresented: $showFilters, kind: .readerSettings, transparent: true) { NavigationStack { ReaderFilters(preferences: preferences) } }
            .sheet(item: $pageExport) { ExportSheet(package: $0) }
            .lvDialog(isPresented: $showMetadata, kind: .bottom) { ReaderMetadataView(values: metadata) }
            .lvDialog(isPresented: $session.showImageMenu, kind: .bottom) {
                LVReaderPageMenu(session: session)
            }
            .lvAlert("error_title", isPresented: Binding(get: { session.ready && session.errorKey != nil }, set: { if !$0 { session.clearError() } })) {
                Button("ok", role: .cancel) { session.clearError() }
            } message: { Text(LocalizedStringKey(session.errorKey ?? "error_save")) }
    }
    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Button { driver.stop(); session.flush(); dismiss() } label: { Image(systemName: "chevron.left").frame(width: 36, height: 36) }.accessibilityLabel(Text("back"))
                Text(session.book.title).lineLimit(1)
                Spacer()
                Button { session.openContents() } label: { Image(systemName: "list.bullet") }.accessibilityLabel(Text("contents"))
                layoutMenu
                hudMenu
                Button { driver.stop(); showSettings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel(Text("settings"))
            }.padding(12).background(theme.surfaceContainer)
            Spacer()
            VStack(spacing: 6) {
                if session.book.kind == .text { charsetMenu }
                if let chapter = session.contents.last(where: { $0.page <= session.page }) { Text(chapter.title).font(.caption).lineLimit(1) }
                Slider(value: Binding(get: { Double(session.page) }, set: { session.jump(Int($0)) }), in: 0...Double(max(1, session.pageCount - 1)), step: 1).disabled(!session.ready)
                Text("\(min(session.pageCount, session.page + 1)) / \(session.pageCount)").font(.caption.monospacedDigit())
                Text(String(format: "%.1f%%", Double(session.page + 1) / Double(max(1, session.pageCount)) * 100)).font(.caption2)
                if siblings.count > 1 { chapterControls }
            }.padding(12).background(theme.surfaceContainer)
        }
    }
    private var hudMenu: some View {
        Menu {
            Button("page_thumbnails") { driver.stop(); stopSlideshow(); showThumbnails = true }
            Button("reader_filters") { driver.stop(); stopSlideshow(); showFilters = true }
            Button("page_metadata") { driver.stop(); stopSlideshow(); actionRequest?.cancel(); actionRequest = session.metadata(page: session.page) { values in metadata = values; metadata["metadata_file"] = metadata["metadata_file"] ?? session.currentPageName; showMetadata = true } }
            Button("copy_page") { exportPage(copy: true, save: false, png: true) }
            Button("share_page") { exportPage(copy: false, save: false, png: true) }
            Button("save_page_png") { exportPage(copy: false, save: true, png: true) }
            Button("save_page_jpeg") { exportPage(copy: false, save: true, png: false) }
            if session.book.kind == .image && !session.isEPUB {
                ForEach(SortField.allCases, id: \.rawValue) { field in Button(LocalizedStringKey(field.label)) { stopSlideshow(); session.selectImageSort(field, descending: session.imageDescending) } }
                Button(session.imageDescending ? "sort_ascending" : "sort_descending") { stopSlideshow(); session.selectImageSort(session.imageSort, descending: !session.imageDescending) }
            }
            if session.isEPUB && (session.epubHasImages || session.epubImages) { Button(session.epubImages ? "epub_body_mode" : "epub_image_mode") { stopSlideshow(); session.toggleEPUBMode() } }
            Button(slideshow.active ? "slideshow_stop" : "slideshow_start") { if slideshow.active { stopSlideshow() } else { startSlideshow() } }
        } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel(Text("reader_hud")).disabled(!session.ready)
    }
    private var chapterControls: some View {
        HStack {
            if let index = siblings.firstIndex(where: { $0.book?.id == session.book.id }) {
                Button("previous_chapter") { if index > 0 { stopSlideshow(); openSibling?(siblings[index - 1]) } }.disabled(index == 0)
                Spacer()
                Menu("chapters") { ForEach(siblings) { item in Button(item.title) { stopSlideshow(); openSibling?(item) } } }
                Spacer()
                Button("next_chapter") { if index + 1 < siblings.count { stopSlideshow(); openSibling?(siblings[index + 1]) } }.disabled(index + 1 >= siblings.count)
            }
        }.font(.caption)
    }
    private func startSlideshow() {
        driver.stop(); stopSlideshow()
        slideshow.start(count: session.pageCount, page: session.page, shuffled: preferences.bool("slideshow_random"))
        guard slideshow.active else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        slideshowTask = Task { @MainActor in
            while !Task.isCancelled, slideshow.active {
                do { try await Task.sleep(nanoseconds: UInt64(min(120, max(1, preferences.integer("slideshow_seconds")))) * 1_000_000_000) } catch { return }
                guard !Task.isCancelled, session.canvasReady, !session.currentRenderFailed else { stopSlideshow(); return }
                guard session.currentDecoded else { continue }
                guard let page = slideshow.advance(loop: preferences.bool("slideshow_loop")) else { stopSlideshow(); return }
                session.jump(page, userInitiated: false)
            }
        }
    }
    private func stopSlideshow() { slideshowTask?.cancel(); slideshowTask = nil; slideshow.stop(); display.update(preferences: preferences, autoPlaying: driver.active) }
    private func exportPage(copy: Bool, save: Bool, png: Bool) {
        driver.stop(); stopSlideshow()
        actionRequest?.cancel(); exportTask?.cancel()
        let page = session.page, generation = session.generation, id = session.pageID(session.page)
        actionRequest = session.render(page: page, target: CGSize(width: min(4096, session.viewport.width * 2), height: min(4096, session.viewport.height * 2)), priority: .action) { result, _ in
            guard generation == session.generation, session.pageID(page) == id else { return }
            do {
                let image = try result.get()
                if copy { UIPasteboard.general.image = image; return }
                exportTask = Task {
                    do {
                        let package = try await FileActions.shared.page(image, page: page, save: save, png: png)
                        try Task.checkCancellation()
                        guard generation == session.generation, session.pageID(page) == id else { return }
                        pageExport = package
                    } catch { if !Task.isCancelled { session.actionFailed() } }
                }
            } catch { session.actionFailed() }
        }
    }

    private var layoutMenu: some View {
        Menu {
            ForEach([ReadingMode.leftToRight, .rightToLeft, .vertical, .webtoon, .continuousVertical, .horizontalStrip], id: \.rawValue) { mode in
                Button(LocalizedStringKey("layout_\(mode.rawValue)")) { stopSlideshow(); session.selectLayout(mode) }
            }
        } label: { Image(systemName: "rectangle.split.2x1") }.accessibilityLabel(Text("reading_layout")).disabled(!session.ready)
    }
    private var charsetMenu: some View {
        Picker("charset", selection: Binding(get: { session.requestedCharset }, set: { value in driver.stop(); session.reload(charset: value) })) {
            ForEach(TextCharset.allCases, id: \.rawValue) { value in Text(LocalizedStringKey(value.label)).tag(value) }
        }.pickerStyle(.menu)
    }
}

@MainActor private struct LVReaderPageMenu: View {
    @ObservedObject var session: ReaderSession
    @Environment(\.lvDismiss) private var close
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("page_menu").font(.system(size: 22))
            Button("contents") { close(); session.openContents() }.frame(minHeight: 48)
            Button("reset_zoom") { session.zoomAction?(1, nil, true); close() }.frame(minHeight: 48)
            Button("cancel", action: close).frame(minHeight: 48)
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }
}
