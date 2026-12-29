import Foundation
import UIKit
import Combine

final class RenderPipeline {
    struct Metadata {
        let count: Int
        let contents: [ContentsEntry]
        let lineHeight: CGFloat
        let offsets: [Int]
        let anchors: [[TextLineAnchor]]
        let charset: TextCharset?
        let epubImageMode: Bool?
        let epubChapters: [EPUBChapterAnchor]
        let epubHasImages: Bool
    }
    private let queue: OperationQueue = {
        let queue = OperationQueue(); queue.name = "LocalViewer.pages"; queue.maxConcurrentOperationCount = 1; queue.qualityOfService = .userInitiated; return queue
    }()
    private var source: ReaderPageSource?
    private let cache = NSCache<NSString, UIImage>()
    init() { cache.totalCostLimit = 96 * 1024 * 1024 }
    func load(url: URL, kind: ReaderKind, charset: TextCharset, size: CGSize, font: Int, line: Int, sort: SortField = .name, descending: Bool = false, epubImages: Bool = false, pdfPassword: String? = nil, textStyle: TextAppearance = TextAppearance(), filesGallery: (GalleryPlan, FilesLease)? = nil, completion: @escaping (Result<Metadata, Error>) -> Void) {
        queue.cancelAllOperations()
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let self = self, let operation = operation, !operation.isCancelled else { return }
            let result: Result<Metadata, Error>
            do {
                self.source = nil; self.cache.removeAllObjects()
                let source: ReaderPageSource
                if let gallery = filesGallery { source = try ImagePageSource(plan: gallery.0, lease: gallery.1) }
                else { source = try PageSourceFactory.open(url: url, kind: kind, charset: charset, width: size.width, height: size.height, font: font, line: line, sort: sort, descending: descending, epubImages: epubImages, pdfPassword: pdfPassword, textStyle: textStyle, isCancelled: { [weak operation] in operation?.isCancelled == true }) }
                guard !operation.isCancelled else { return }
                self.source = source
                let text = (source as? TextPageSource) ?? (source as? EPUBPageSource)?.textSource
                result = .success(Metadata(count: source.pageCount, contents: source.contents, lineHeight: text?.lineHeight ?? 0,
                                           offsets: text != nil ? (0..<source.pageCount).map { source.textOffset(page: $0) ?? 0 } : [], anchors: text?.pages.map(\.anchors) ?? [], charset: text?.charset, epubImageMode: (source as? EPUBPageSource).map { $0.textSource == nil }, epubChapters: (source as? EPUBPageSource)?.chapterAnchors ?? [], epubHasImages: (source as? EPUBPageSource)?.document.imagePaths.isEmpty == false))
            } catch { result = .failure(error) }
            guard !operation.isCancelled else { return }
            DispatchQueue.main.async { if !operation.isCancelled { completion(result) } }
        }
        queue.addOperation(operation)
    }
    @discardableResult func render(page: Int, target: CGSize, completion: @escaping (Result<UIImage, Error>, CGFloat) -> Void) -> Operation {
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let self = self, let operation = operation, !operation.isCancelled, let source = self.source else { return }
            let key = "\(page)-\(Int(target.width))-\(Int(target.height))" as NSString
            var aspect: CGFloat = 0.7
            let result: Result<UIImage, Error> = Result {
                if let cached = self.cache.object(forKey: key) { aspect = source.aspectRatio(page: page); return cached }
                let image = try autoreleasepool { try source.render(page: page, target: target) }
                aspect = source.aspectRatio(page: page)
                if let cg = image.cgImage { self.cache.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height) }
                return image
            }
            guard !operation.isCancelled else { return }
            let finalAspect = aspect
            DispatchQueue.main.async { if !operation.isCancelled { completion(result, finalAspect) } }
        }
        queue.addOperation(operation); return operation
    }
    func close() {
        queue.cancelAllOperations()
        queue.addOperation { [weak self] in self?.source = nil; self?.cache.removeAllObjects() }
    }
    @discardableResult func metadata(page: Int, completion: @escaping ([String: String]) -> Void) -> Operation {
        let job = BlockOperation()
        job.addExecutionBlock { [weak self, weak job] in
            guard let job = job, !job.isCancelled else { return }
            let values = self?.source?.metadata(page: page) ?? [:]
            DispatchQueue.main.async { if !job.isCancelled { completion(values) } }
        }
        queue.addOperation(job); return job
    }
}

@MainActor final class ReaderSession: ObservableObject {
    @Published private(set) var book: Book
    let preferences: ReaderPreferences
    let store: LibraryStore
    let pipeline = RenderPipeline()
    @Published var page: Int
    @Published private(set) var pageCount: Int
    @Published private(set) var ready = false
    @Published private(set) var canvasReady = false
    @Published private(set) var errorKey: String?
    @Published private(set) var contents: [ContentsEntry] = []
    @Published var layout: ReadingMode
    @Published var menuVisible = true
    @Published private(set) var interactionGeneration = 0
    @Published var showContents = false
    @Published var showImageMenu = false
    @Published private(set) var generation = 0
    @Published private(set) var charset: TextCharset
    @Published private(set) var requestedCharset: TextCharset
    var progress: ReadingProgress
    var offsets: [Int] = []
    var anchors: [[TextLineAnchor]] = []
    private var chapterPages: [Int] = []
    var lineHeight: CGFloat = 20
    var viewport = CGSize(width: 360, height: 640)
    var scrollAction: ((Double) -> Bool)?
    var pageAction: ((Int) -> Bool)?
    var jumpAction: ((Int, Double) -> Void)?
    var zoomAction: ((CGFloat, CGPoint?, Bool) -> Void)?
    var zoomPanAction: ((CGPoint) -> Void)?
    var zoomScaleAction: (() -> CGFloat)?
    var zoomTargetAction: ((CGPoint) -> Void)?
    var resetGestureAction: (() -> Void)?
    var stopAction: (() -> Void)?
    private var saveTask: Task<Void, Never>?
    private var sortTask: Task<Void, Never>?
    private var sourceURL: URL?
    private let suppliedURL: URL?
    private let accessLease: FilesLease?
    private let saveToLibrary: Bool
    private let input: ReaderInput?
    private let galleryCommit: ((ReadingProgress, Int, Int) async -> Void)?
    private let galleryEnd: (() async -> Void)?
    private var galleryPlan: GalleryPlan?
    private var remoteSource: RemoteImagePageSource?
    private var measuredAspects: [String: CGFloat] = [:]
    private var displayedPages = Set<String>()
    private var successfulPageID: String?
    private var commitSequence = 0
    private var explicitLease: FilesLease?

    private var pdfPassword: String?
    @Published var imageSort: SortField = .name
    @Published var imageDescending = false
    @Published var epubImages = false
    @Published private(set) var epubHasImages = false
    private var epubChapters: [EPUBChapterAnchor] = []
    private var loadedFont = 24
    private var loadedLine = 150
    private var loadedStyle = TextAppearance()
    private var theme: ThemeColors?
    private var open = false
    private var loadGeneration = 0
    private var successfulSnapshot: (progress: ReadingProgress, count: Int, charset: TextCharset)
    private var failedPages = Set<Int>()

    init(book: Book, store: LibraryStore, preferences: ReaderPreferences, sourceURL: URL? = nil, lease: FilesLease? = nil, saveToLibrary: Bool = true, input: ReaderInput? = nil, galleryCommit: ((ReadingProgress, Int, Int) async -> Void)? = nil, galleryEnd: (() async -> Void)? = nil, historyPermitted: @escaping () -> Bool = { true }) {
        self.book = book; self.store = store; self.preferences = preferences
        suppliedURL = sourceURL; accessLease = lease; self.saveToLibrary = saveToLibrary
        self.input = input; self.galleryCommit = galleryCommit; self.galleryEnd = galleryEnd; self.historyPermitted = historyPermitted; galleryPlan = input?.plan
        page = book.progress.realPage; pageCount = book.pageCount; progress = book.progress
        layout = preferences.layout; charset = book.charset
        requestedCharset = book.charset
        successfulSnapshot = (book.progress, book.pageCount, book.charset)
        if input?.plan == nil || historyPermitted() {
            imageSort = SortField.allCases[min(2, max(0, preferences.integer("reader_sort_" + book.id.uuidString)))]
            imageDescending = preferences.bool("reader_descending_" + book.id.uuidString)
        }
        epubImages = preferences.bool("reader_epub_images_" + book.id.uuidString)
        if let plan = galleryPlan {
            page = plan.startIndex; pageCount = plan.pages.count
            progress = ReadingProgress(realPage: page, pageFraction: plan.fraction)
            if case .sorted(let field, let descending) = plan.order { imageSort = field; imageDescending = descending }
            successfulSnapshot = (progress, pageCount, book.charset)
        }
    }
    var horizontal: Bool { layout.horizontal || (layout == .webtoon && book.kind == .image && viewport.width > viewport.height && preferences.integer("pref_webtoon_landscape_mode") == 1) }
    var textStyle: TextAppearance {
        var style = preferences.textAppearance
        style.background = theme?.background.hex; style.foreground = theme?.foreground.hex
        if preferences.integer("reader_background") == 1 { style.background = 0; style.foreground = 0xFFFFFF }
        if preferences.integer("reader_background") == 2 { style.background = 0xF5EDD4; style.foreground = 0x252525 }
        return style
    }
    var readerBackground: UIColor { textStyle.background.map { UIColor(rgb: $0) } ?? .systemBackground }
    func setTheme(_ colors: ThemeColors) { guard theme != colors else { return }; theme = colors; preferencesChanged() }
    var rtl: Bool { layout == .rightToLeft || (horizontal && continuous && preferences.bool("pref_webtoon_rtl")) }
    var continuous: Bool { layout.continuous }
    var autoMode: AutoTurnMode { preferences.autoMode(kind: book.kind, layout: layout) }
    var holdZoom: CGFloat {
        let value = preferences.integer("pref_press_hold_zoom")
        return book.kind != .text && [120, 140, 160, 180, 200].contains(value) ? CGFloat(value) / 100 : 0
    }
    var cover: Bool {
        let value = preferences.integer("pref_landscape_cover_mode")
        return value == 1 || (value == 0 && book.detectedWideCover == true)
    }
    var spread: SpreadLayout {
        let landscape = viewport.width > viewport.height
        let pdfContinuousDual = book.kind == .pdf && continuous && landscape && preferences.integer("pref_pdf_webtoon_landscape_mode") == 2
        return SpreadLayout(pageCount: pageCount, dual: book.kind != .text && landscape && preferences.bool("pref_dual_page_landscape") && (!continuous || pdfContinuousDual), cover: cover, rtl: rtl)
    }
    func begin() {
        guard !open else { return }; open = true
        if let input = input {
            switch input {
            case .remoteGallery(_, let entries, let provider, let revision, let epoch, let container, let cache):
                remoteSource = RemoteImagePageSource(entries: entries, provider: provider, revision: revision, epoch: epoch, container: container, cache: cache)
                remoteSource?.historyPermitted = historyPermitted
                reload(); return
            case .filesGallery(_, let lease): explicitLease = lease; sourceURL = lease.root; reload(); return
            case .document(let url, _): sourceURL = url; reload(); return
            }
        }
        Task {
            let url: URL
            if let supplied = suppliedURL { url = supplied } else { url = await store.sourceURL(book) }
            guard open else { return }; sourceURL = url; reload()
        }
    }
    func reload(charset requested: TextCharset? = nil) {
        guard open else { return }
        if remoteSource != nil, let plan = galleryPlan {
            remoteSource?.cancelRequests()
            stopAction?(); saveTask?.cancel(); ready = false; errorKey = nil
            loadGeneration += 1; failedPages.removeAll(); pageCount = plan.pages.count
            page = min(max(0, page), max(0, pageCount - 1)); progress.realPage = page
            if !continuous { progress.pageFraction = 0 }
            ready = true; invalidateCanvas(); return
        }
        guard let url = sourceURL else { return }
        stopAction?(); saveTask?.cancel(); ready = false; errorKey = nil; invalidateCanvas()
        loadGeneration += 1
        let token = loadGeneration
        let attemptedCharset = requested ?? requestedCharset
        requestedCharset = attemptedCharset
        loadedFont = preferences.integer("pref_ebook_font_size"); loadedLine = preferences.integer("pref_ebook_line_height")
        loadedStyle = textStyle
        pipeline.load(url: url, kind: book.kind, charset: attemptedCharset, size: viewport, font: loadedFont, line: loadedLine, sort: imageSort, descending: imageDescending, epubImages: epubImages, pdfPassword: pdfPassword, textStyle: loadedStyle, filesGallery: galleryPlan.flatMap { plan in explicitLease.map { (plan, $0) } }) { [weak self] result in
            guard let self = self, self.open, token == self.loadGeneration else { return }
            switch result {
            case .failure(let error): self.requestedCharset = self.charset; self.errorKey = Self.message(error)
            case .success(let metadata):
                if let imageMode = metadata.epubImageMode { self.book.kind = imageMode ? .image : .text }
                self.epubHasImages = metadata.epubHasImages; self.epubChapters = metadata.epubChapters
                self.pageCount = metadata.count; self.contents = metadata.contents; self.lineHeight = metadata.lineHeight
                self.chapterPages = metadata.contents.map(\.page)
                self.offsets = metadata.offsets; self.anchors = metadata.anchors
                if let id = self.progress.chapterID, let anchor = metadata.epubChapters.first(where: { $0.id == id }), !metadata.offsets.isEmpty {
                    self.progress.characterOffset = anchor.offset + min(EPUBParser.maxTotalText, max(0, self.progress.chapterOffset ?? 0))
                }
                if let offset = self.progress.characterOffset, !metadata.offsets.isEmpty {
                    self.page = TextNavigation.page(for: offset, starts: metadata.offsets)
                    if self.continuous, metadata.anchors.indices.contains(self.page), offset > metadata.offsets[self.page] {
                        self.progress.pageFraction = metadata.anchors[self.page].last(where: { $0.offset <= offset })?.fraction ?? 0
                    } else { self.progress.pageFraction = 0 }
                }
                self.page = min(max(0, self.page), max(0, metadata.count - 1))
                self.progress.realPage = self.page
                if !self.continuous { self.progress.pageFraction = 0 }
                self.charset = attemptedCharset; self.requestedCharset = attemptedCharset
                self.successfulSnapshot = (self.progress, metadata.count, attemptedCharset)
                self.failedPages.removeAll()
                self.ready = true
                self.invalidateCanvas()
                self.scheduleSave()
            }
        }
    }
    static func message(_ error: Error) -> String {
        switch error as? DocumentError {
        case .encrypted: return "error_encrypted"
        case .tooLarge: return "error_too_large"
        case .unsupported: return "error_unsupported"
        case .empty: return "error_empty"
        default: return "error_document"
        }
    }
    func clearError() { errorKey = nil }
    func actionFailed() { errorKey = "error_save" }
    func unlockPDF(_ password: String) { pdfPassword = password; reload() }
    func resized(_ size: CGSize) {
        guard size.width > 0, size.height > 0, abs(size.width - viewport.width) > 1 || abs(size.height - viewport.height) > 1 else { return }
        stopAction?(); viewport = size
        if book.kind == .text && sourceURL != nil { reload() }
        else if ready { invalidateCanvas() }
    }
    func preferencesChanged() {
        guard ready else { return }
        if book.kind == .text && (loadedFont != preferences.integer("pref_ebook_font_size") || loadedLine != preferences.integer("pref_ebook_line_height") || loadedStyle != textStyle) { reload() }
        else { stopAction?(); invalidateCanvas() }
    }
    func selectLayout(_ mode: ReadingMode) {
        guard ready, layout != mode else { return }
        stopAction?(); layout = mode; preferences.set("pref_default_reading_mode_key", mode.rawValue)
        if !continuous { progress.pageFraction = 0; successfulSnapshot.progress.pageFraction = 0 }
        invalidateCanvas()
    }
    func prepareTextScroll() {
        guard ready, book.kind == .text, !continuous || horizontal else { return }
        layout = .continuousVertical; invalidateCanvas()
    }
    func invalidateCanvas() { canvasReady = false; generation += 1 }
    func restoringCanvas() { canvasReady = false }
    func restoredCanvas(generation token: Int) { if ready && token == generation { canvasReady = true } }
    var currentRenderFailed: Bool {
        spread.pages(in: spread.slot(for: page)).compactMap { $0 }.contains { failedPages.contains($0) }
    }
    func rendered(page: Int, result: Result<UIImage, Error>, visible: Bool) {
        switch result {
        case .success:
            failedPages.remove(page)
            if let id = pageID(page) { displayedPages.insert(id) }
            if visible && page == self.page { updateGallerySnapshot() }
        case .failure:
            if let id = pageID(page), displayedPages.contains(id) { return }
            failedPages.insert(page); if visible { stopAction?() }
        }
    }
    func updateProgress(page: Int, fraction: Double) {
        guard ready else { return }
        let safe = min(max(0, page), max(0, pageCount - 1))
        if self.page != safe { self.page = safe }
        let chapter = chapterPages.first.map { $0 <= safe } == true ? TextNavigation.page(for: safe, starts: chapterPages) : nil
        let anchor = anchors.indices.contains(safe) ? (anchors[safe].last(where: { $0.fraction <= fraction })?.offset ?? offsets[safe]) : nil
        var next = ReadingProgress(realPage: safe, chapterIndex: chapter, characterOffset: anchor, pageFraction: ReaderRules.clamp(fraction, 0, 1))
        if let epub = epubChapters.last(where: { book.kind == .text ? $0.offset <= (anchor ?? offsets[safe]) : $0.page <= safe }) {
            next.chapterID = epub.id; next.chapterOffset = book.kind == .text ? max(0, (anchor ?? offsets[safe]) - epub.offset) : max(0, safe - epub.page)
        }
        guard progress != next else { return }; progress = next
        if galleryPlan != nil { updateGallerySnapshot() }
        else { successfulSnapshot = (next, pageCount, charset); scheduleSave() }
    }
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            guard let self = self else { return }; await self.persist()
        }
    }
    private func persist() async {
        if let commit = galleryCommit {
            guard let id = successfulPageID, displayedPages.contains(id) else { return }
            var snapshot = successfulSnapshot.progress
            if let page = galleryPlan?.pages.firstIndex(where: { $0.id == id }) { snapshot.realPage = page }
            snapshot.chapterID = ReaderInput.anchor(id)
            commitSequence += 1
            await commit(snapshot, successfulSnapshot.count, commitSequence); return
        }
        guard saveToLibrary else { return }
        let snapshot = successfulSnapshot
        do { try await store.saveProgress(id: book.id, progress: snapshot.progress, pageCount: snapshot.count, charset: snapshot.charset) }
        catch { errorKey = "error_save" }
    }
    func flush() { saveTask?.cancel(); saveTask = nil; Task { await persist() } }
    func end() {
        stopAction?(); saveTask?.cancel(); saveTask = nil; sortTask?.cancel(); sortTask = nil
        Task { await persist(); await galleryEnd?() }
        open = false; loadGeneration += 1; invalidateCanvas(); remoteSource?.close(); remoteSource = nil; pipeline.close()
        pdfPassword = nil
        scrollAction = nil; pageAction = nil; jumpAction = nil; zoomAction = nil; zoomPanAction = nil; zoomScaleAction = nil; zoomTargetAction = nil; resetGestureAction = nil
    }
    @discardableResult func turn(_ direction: Int) -> Bool { pageAction?(direction) ?? false }
    @discardableResult func scroll(_ distance: Double) -> Bool { scrollAction?(distance) ?? false }
    func jump(_ page: Int, userInitiated: Bool = true) { if userInitiated { noteInteraction() }; stopAction?(); jumpAction?(min(max(0, page), max(0, pageCount - 1)), 0) }
    func noteInteraction() { interactionGeneration &+= 1 }
    func tap(at point: CGPoint) {
        if gallery { zoomTargetAction?(point) }
        noteInteraction()
        let action = ReaderRules.tap(x: Double(point.x / max(1, viewport.width)), y: Double(point.y / max(1, viewport.height)), horizontal: horizontal, rtl: rtl)
        switch action {
        case .menu: menuVisible.toggle()
        case .previous: if continuous { _ = scroll(-Double((horizontal ? viewport.width : viewport.height) * 0.75)) } else { _ = turn(-1) }
        case .next: if continuous { _ = scroll(Double((horizontal ? viewport.width : viewport.height) * 0.75)) } else { _ = turn(1) }
        }
    }
    func openContents() { stopAction?(); showContents = true }
    var isEPUB: Bool { galleryPlan == nil && (input?.documentURL?.pathExtension.lowercased() == "epub" || (input == nil && book.sourceName.lowercased().hasSuffix(".epub"))) }
    func selectImageSort(_ field: SortField, descending: Bool) {
        guard imageSort != field || imageDescending != descending || galleryPlan?.order == .server else { return }
        imageSort = field; imageDescending = descending
        if galleryPlan == nil || historyPermitted() {
            preferences.set("reader_sort_" + book.id.uuidString, SortField.allCases.firstIndex(of: field) ?? 0)
            preferences.set("reader_descending_" + book.id.uuidString, descending)
        }
        if let current = galleryPlan, let id = pageID(page) {
            sortTask?.cancel(); let token = loadGeneration
            sortTask = Task { [weak self] in
                let next = try? await Task.detached { try GalleryRules.plan(current.pages, order: .sorted(field, descending: descending), selectedID: id) }.value
                guard let self = self, let next = next, !Task.isCancelled, self.open, token == self.loadGeneration else { return }
                self.galleryPlan = next; self.page = next.startIndex; self.progress.realPage = self.page; self.progress.pageFraction = 0
                self.book.detectedWideCover = next.pages.first.flatMap { self.measuredAspects[$0.id] }.map { $0 > 1 }
                self.reload()
            }
            return
        }
        page = 0; progress = ReadingProgress(); reload()
    }
    var gallery: Bool { galleryPlan != nil }
    var currentPageName: String { galleryPlan.flatMap { $0.pages.indices.contains(page) ? $0.pages[page].name : nil } ?? book.sourceName }
    func pageID(_ page: Int) -> String? { galleryPlan.flatMap { $0.pages.indices.contains(page) ? $0.pages[page].id : nil } }
    func aspect(_ page: Int) -> CGFloat { pageID(page).flatMap { measuredAspects[$0] } ?? 0.7 }
    var currentDecoded: Bool { !gallery || pageID(page).map { displayedPages.contains($0) } == true }
    var historyPermitted: () -> Bool = { true }
    func focus(_ page: Int) { updateProgress(page: page, fraction: progress.pageFraction) }
    private func updateGallerySnapshot() {
        guard let id = pageID(page), displayedPages.contains(id), !failedPages.contains(page) else { return }
        var snapshot = progress; snapshot.chapterID = ReaderInput.anchor(id)
        snapshot.pageFraction = continuous ? snapshot.pageFraction : 0
        successfulPageID = id; successfulSnapshot = (snapshot, pageCount, charset); scheduleSave()
    }
    @discardableResult func render(page: Int, target: CGSize, priority: GalleryPriority = .visible, completion: @escaping (Result<UIImage, Error>, CGFloat) -> Void) -> ReaderRequest {
        let token = loadGeneration, id = pageID(page)
        let deliver: (Result<UIImage, Error>, CGFloat) -> Void = { [weak self] result, ratio in
            guard let self = self, self.open, token == self.loadGeneration, self.pageID(page) == id else { return }
            if case .success = result, let id = id {
                self.measuredAspects[id] = ratio
                if page == 0, self.book.detectedWideCover != (ratio > 1) {
                    let before = self.spread
                    self.book.detectedWideCover = ratio > 1
                    if before != self.spread { self.invalidateCanvas() }
                }
            }
            if case .failure(let error) = result {
                let failure = HTTPTransport.failure(error)
                if [.authentication, .permission, .changed, .notFound].contains(failure) { self.errorKey = failure.key; self.stopAction?() }
            }
            completion(result, ratio)
        }
        if let remote = remoteSource, let id = id { return remote.render(id: id, target: target, priority: priority, completion: deliver) }
        return ReaderRequest(pipeline.render(page: page, target: target, completion: deliver))
    }
    func prefetch(page: Int, target: CGSize, completion: @escaping () -> Void) -> ReaderRequest {
        if let remote = remoteSource, let id = pageID(page) { return remote.prefetch(id: id, completion: completion) }
        return render(page: page, target: target, priority: .prefetch) { _, _ in completion() }
    }
    @discardableResult func metadata(page: Int, completion: @escaping ([String: String]) -> Void) -> ReaderRequest {
        if let remote = remoteSource, let id = pageID(page) { return remote.metadata(id: id, completion: completion) }
        let token = loadGeneration, id = pageID(page)
        return ReaderRequest(pipeline.metadata(page: page) { [weak self] values in
            guard let self = self, self.open, token == self.loadGeneration, self.pageID(page) == id else { return }
            completion(values)
        })
    }
    func toggleEPUBMode() {
        preferences.rememberProgress(progress, key: "epub_progress_\(epubImages)_" + book.id.uuidString)
        epubImages.toggle(); preferences.set("reader_epub_images_" + book.id.uuidString, epubImages)
        progress = preferences.readingProgress(key: "epub_progress_\(epubImages)_" + book.id.uuidString) ?? ReadingProgress()
        page = progress.realPage; reload()
    }
}
