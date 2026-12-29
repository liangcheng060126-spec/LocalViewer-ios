import Foundation
import SwiftUI
import UIKit

@MainActor struct ReaderCanvas: UIViewControllerRepresentable {
    @ObservedObject var session: ReaderSession
    @ObservedObject var driver: AutoTurnDriver
    func makeUIViewController(context: Context) -> ReaderCanvasController { ReaderCanvasController(session: session, driver: driver) }
    func updateUIViewController(_ controller: ReaderCanvasController, context: Context) { controller.refresh() }
    static func dismantleUIViewController(_ controller: ReaderCanvasController, coordinator: ()) { controller.detach() }
}

@MainActor final class ReaderCanvasController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UICollectionViewDataSourcePrefetching {
    let session: ReaderSession
    let driver: AutoTurnDriver
    private let flow = UICollectionViewFlowLayout()
    private var collection: UICollectionView!
    private var gestures: ReaderGestures?
    private var generation = -1
    private var aspects: [Int: CGFloat] = [:]
    private var visibleSpread = SpreadLayout(pageCount: 0, dual: false, cover: false, rtl: false)
    private var pendingRestore = false
    private var aspectUpdatePending = false
    private var zoomOrigin = CGPoint.zero
    private weak var zoomCell: ReaderPageCell?
    private var zoomBinding: UUID?
    private var prefetchJobs: [IndexPath: [ReaderRequest]] = [:]
    private var prefetchTokens: [IndexPath: UUID] = [:]
    init(session: ReaderSession, driver: AutoTurnDriver) { self.session = session; self.driver = driver; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.isMultipleTouchEnabled = true
        flow.minimumLineSpacing = 0; flow.minimumInteritemSpacing = 0
        collection = UICollectionView(frame: .zero, collectionViewLayout: flow)
        collection.backgroundColor = .systemBackground; collection.contentInsetAdjustmentBehavior = .never
        collection.dataSource = self; collection.delegate = self; collection.prefetchDataSource = self
        collection.register(ReaderPageCell.self, forCellWithReuseIdentifier: "page")
        view.addSubview(collection)
        gestures = ReaderGestures(controller: self, session: session, driver: driver)
        session.pageAction = { [weak self] in self?.turn($0) ?? false }
        session.scrollAction = { [weak self] in self?.scroll($0) ?? false }
        session.jumpAction = { [weak self] page, fraction in self?.jump(page, fraction: fraction) }
        session.zoomAction = { [weak self] scale, point, animated in self?.zoom(scale, point: point, animated: animated) }
        session.zoomPanAction = { [weak self] delta in self?.panZoom(delta) }
        session.zoomTargetAction = { [weak self] in self?.selectZoomTarget(at: $0) }
        session.zoomScaleAction = { [weak self] in self?.selectedZoomCell()?.zoom.zoomScale ?? 1 }
        session.resetGestureAction = { [weak self] in self?.gestures?.reset() }
        refresh()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        if collection.frame.size != size {
            collection.frame = view.bounds
            session.resized(size)
            flow.invalidateLayout(); pendingRestore = true
        }
        if pendingRestore && session.ready && generation == session.generation {
            if jump(session.page, fraction: session.progress.pageFraction) {
                pendingRestore = false; session.restoredCanvas(generation: generation)
            }
        }
    }
    func refresh() {
        guard isViewLoaded, generation != session.generation || (session.ready && visibleSpread.pageCount != session.pageCount) else { return }
        let background = session.readerBackground
        view.backgroundColor = background; collection.backgroundColor = background
        generation = session.generation
        pendingRestore = true
        if !driver.active { gestures?.reset() }
        zoomCell = nil; zoomBinding = nil
        visibleSpread = session.ready ? session.spread : SpreadLayout(pageCount: 0, dual: false, cover: false, rtl: false)
        flow.scrollDirection = session.horizontal ? .horizontal : .vertical
        collection.isPagingEnabled = !session.continuous
        collection.alwaysBounceVertical = !session.horizontal; collection.alwaysBounceHorizontal = session.horizontal
        aspects = Dictionary(uniqueKeysWithValues: (0..<session.pageCount).map { ($0, session.aspect($0)) })
        prefetchJobs.values.flatMap { $0 }.forEach { $0.cancel() }; prefetchJobs.removeAll(); prefetchTokens.removeAll()
        for case let cell as ReaderPageCell in collection.visibleCells { cell.cancel() }
        collection.reloadData(); flow.invalidateLayout(); collection.layoutIfNeeded()
        pendingRestore = true; view.setNeedsLayout()
    }
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        prefetchJobs.values.flatMap { $0 }.forEach { $0.cancel() }; prefetchJobs = [:]; prefetchTokens = [:]
        Task { await GalleryDecoder.shared.clear(); await RemoteGalleryLoader.shared.releaseBuffers() }
    }
    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ReaderPageCell)?.cancel()
    }
    func detach() {
        driver.stop(); session.restoringCanvas()
        gestures?.reset(); gestures = nil
        prefetchJobs.values.flatMap { $0 }.forEach { $0.cancel() }; prefetchJobs.removeAll(); prefetchTokens.removeAll()
        for case let cell as ReaderPageCell in collection.visibleCells { cell.cancel() }
    }
    private var reversed: Bool { session.horizontal && session.rtl }
    private func logical(_ visual: Int) -> Int { reversed ? visibleSpread.count - 1 - visual : visual }
    private func visual(_ logical: Int) -> Int { reversed ? visibleSpread.count - 1 - logical : logical }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { visibleSpread.count }
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let target = CGSize(width: min(4096, max(1, view.bounds.width * UIScreen.main.scale)), height: min(4096, max(1, view.bounds.height * UIScreen.main.scale)))
        for index in indexPaths.prefix(2) where prefetchJobs[index] == nil && abs(logical(index.item) - visibleSpread.slot(for: session.page)) <= 1 {
            guard prefetchJobs.count < 2 else { break }
            let pages = visibleSpread.pages(in: logical(index.item)).compactMap { $0 }, binding = UUID()
            var remaining = pages.count
            prefetchTokens[index] = binding
            prefetchJobs[index] = pages.map { page in
                session.prefetch(page: page, target: target) { [weak self] in
                    guard let self = self, self.prefetchTokens[index] == binding else { return }
                    remaining -= 1
                    if remaining == 0 { self.prefetchJobs.removeValue(forKey: index); self.prefetchTokens.removeValue(forKey: index) }
                }
            }
        }
    }
    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for index in indexPaths { prefetchTokens.removeValue(forKey: index); prefetchJobs.removeValue(forKey: index)?.forEach { $0.cancel() } }
    }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "page", for: indexPath) as? ReaderPageCell else { return UICollectionViewCell() }
        let pages = visibleSpread.pages(in: logical(indexPath.item))
        let token = generation
        let target = CGSize(width: min(4096, max(1, view.bounds.width * UIScreen.main.scale)), height: min(4096, max(1, view.bounds.height * UIScreen.main.scale)))
        cell.configure(pages: pages, gap: session.preferences.bool("pref_dual_page_gap") ? 8 : 0)
        cell.setBackground(view.backgroundColor ?? .systemBackground)
        gestures?.coordinate(cell.zoom.panGestureRecognizer)
        let binding = cell.binding
        cell.onRetry = { [weak self, weak cell] in
            guard let self = self, let cell = cell, cell.binding == binding,
                  let index = self.collection.indexPath(for: cell) else { return }
            self.collection.reloadItems(at: [index])
        }
        for (position, page) in pages.enumerated() {
            guard let page = page else { continue }
            let request = session.render(page: page, target: target) { [weak self, weak cell] result, ratio in
                guard let self = self, let cell = cell, self.generation == token, cell.binding == binding else { return }
                cell.show(result, at: position)
                self.session.rendered(page: page, result: result, visible: self.collection.indexPathsForVisibleItems.contains(indexPath))
                guard case .success = result else { return }
                let clamped = min(20, max(0.05, ratio))
                if self.aspects[page] != clamped {
                    self.aspects[page] = clamped
                    if self.session.continuous { self.scheduleAspectLayout() }
                }
            }
            cell.requests.append(request)
        }
        // The visible subscription takes over shared bytes; the prefetch handle
        // is released by its completion, never before that subscription registers.
        cell.onMagnify = { [weak self, weak cell] in
            guard let self = self, let cell = cell, cell.binding == binding, cell.zoom.zoomScale > 1.05 else { return }
            let ratio = min(3, cell.zoom.zoomScale)
            let high = CGSize(width: min(8192, target.width * ratio), height: min(8192, target.height * ratio))
            for (position, page) in pages.enumerated() {
                guard let page = page else { continue }
                let request = self.session.render(page: page, target: high) { [weak cell, weak self] result, _ in
                    guard let self = self, let cell = cell, self.generation == token, cell.binding == binding else { return }
                    cell.show(result, at: position)
                    self.session.rendered(page: page, result: result, visible: self.collection.indexPathsForVisibleItems.contains(indexPath))
                    if case .success = result { self.aspects[page] = self.session.aspect(page) }
                }
                cell.requests.append(request)
            }
        }
        return cell
    }
    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let size = collection.bounds.size
        guard session.continuous else { return CGSize(width: max(1, size.width), height: max(1, size.height)) }
        let pages = visibleSpread.pages(in: logical(indexPath.item))
        let ratio = pages.map { $0.map { aspects[$0] ?? 0.7 } ?? 0.7 }.reduce(CGFloat(0), +)
        if session.horizontal { return CGSize(width: min(32000, max(1, size.height * ratio)), height: max(1, size.height)) }
        return CGSize(width: max(1, size.width), height: min(32000, max(1, size.width / max(0.05, ratio))))
    }
    private func scheduleAspectLayout() {
        guard !aspectUpdatePending else { return }; aspectUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }; self.aspectUpdatePending = false
            guard !self.collection.isDragging, !self.collection.isDecelerating, self.session.ready, self.generation == self.session.generation else { return }
            let page = self.session.page, fraction = self.session.progress.pageFraction
            self.pendingRestore = true; self.session.restoringCanvas(); self.flow.invalidateLayout(); self.collection.layoutIfNeeded()
            if self.jump(page, fraction: fraction) { self.pendingRestore = false; self.session.restoredCanvas(generation: self.generation) }
            else { self.view.setNeedsLayout() }
        }
    }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate, session.continuous { scheduleAspectLayout() } }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { if session.continuous { scheduleAspectLayout() } }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { captureProgress() }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { session.noteInteraction(); if driver.active { driver.stop() } }
    func captureProgress() {
        guard !pendingRestore, session.ready, session.canvasReady, generation == session.generation, visibleSpread.count > 0 else { return }
        let viewport = CGRect(origin: collection.contentOffset, size: collection.bounds.size)
        let attributes = (flow.layoutAttributesForElements(in: viewport) ?? []).filter { $0.representedElementCategory == .cell }
        let sorted = attributes.sorted {
            session.horizontal ? (reversed ? $0.frame.maxX > $1.frame.maxX : $0.frame.minX < $1.frame.minX) : $0.frame.minY < $1.frame.minY
        }
        guard let first = sorted.first else { return }
        let slot = logical(first.indexPath.item)
        let pages = visibleSpread.pages(in: slot).compactMap { $0 }
        guard let page = GalleryRules.focus(pages: pages, current: session.page) else { return }
        let fraction: CGFloat
        if session.horizontal { fraction = reversed ? (first.frame.maxX - viewport.maxX) / max(1, first.frame.width) : (viewport.minX - first.frame.minX) / max(1, first.frame.width) }
        else { fraction = (viewport.minY - first.frame.minY) / max(1, first.frame.height) }
        for index in Array(prefetchJobs.keys) where abs(logical(index.item) - slot) > 1 {
            prefetchTokens.removeValue(forKey: index); prefetchJobs.removeValue(forKey: index)?.forEach { $0.cancel() }
        }
        session.updateProgress(page: page, fraction: session.continuous ? Double(max(0, fraction)) : 0)
        if session.currentRenderFailed && driver.active { driver.stop() }
    }
    @discardableResult func jump(_ page: Int, fraction: Double) -> Bool {
        guard visibleSpread.count > 0, collection.bounds.width > 0, collection.bounds.height > 0 else { return false }
        let restoredFraction = session.continuous ? ReaderRules.clamp(fraction, 0, 1) : 0
        let restoring = pendingRestore
        pendingRestore = true
        defer { pendingRestore = restoring }
        collection.layoutIfNeeded()
        let index = IndexPath(item: visual(visibleSpread.slot(for: page)), section: 0)
        guard let frame = flow.layoutAttributesForItem(at: index)?.frame else { return false }
        var offset: CGPoint
        if session.horizontal {
            let x = reversed ? frame.maxX - collection.bounds.width - frame.width * CGFloat(restoredFraction) : frame.minX + frame.width * CGFloat(restoredFraction)
            offset = CGPoint(x: x, y: 0)
        } else { offset = CGPoint(x: 0, y: frame.minY + frame.height * CGFloat(restoredFraction)) }
        offset = bounded(offset)
        collection.setContentOffset(offset, animated: false)
        session.updateProgress(page: page, fraction: restoredFraction)
        return true
    }
    private func bounded(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(0, collection.contentSize.width - collection.bounds.width), max(0, point.x)), y: min(max(0, collection.contentSize.height - collection.bounds.height), max(0, point.y)))
    }
    func turn(_ direction: Int) -> Bool {
        let slot = visibleSpread.slot(for: session.page) + direction
        guard slot >= 0, slot < visibleSpread.count, let page = visibleSpread.pages(in: slot).compactMap({ $0 }).min() else { return false }
        let old = collection.contentOffset
        jump(page, fraction: 0)
        return abs(old.x - collection.contentOffset.x) + abs(old.y - collection.contentOffset.y) > 0.01
    }
    func scroll(_ distance: Double) -> Bool {
        guard session.ready else { return true }
        let old = collection.contentOffset
        let next = bounded(session.horizontal ? CGPoint(x: old.x + CGFloat(distance) * (reversed ? -1 : 1), y: old.y) : CGPoint(x: old.x, y: old.y + CGFloat(distance)))
        collection.setContentOffset(next, animated: false)
        return abs(next.x - old.x) + abs(next.y - old.y) > 0.00001 || distance == 0
    }
    private func currentCell() -> ReaderPageCell? {
        collection.cellForItem(at: IndexPath(item: visual(visibleSpread.slot(for: session.page)), section: 0)) as? ReaderPageCell
    }
    private func selectZoomTarget(at point: CGPoint) {
        let local = collection.convert(point, from: view)
        guard let index = collection.indexPathForItem(at: local), let cell = collection.cellForItem(at: index) as? ReaderPageCell else {
            zoomCell = nil; zoomBinding = nil; return
        }
        zoomCell = cell; zoomBinding = cell.binding
        let localPoint = cell.convert(local, from: collection)
        let position = localPoint.x >= cell.bounds.width / 2 ? 1 : 0
        if cell.pages.indices.contains(position), let page = cell.pages[position] { session.focus(page) }
    }
    private func selectedZoomCell() -> ReaderPageCell? {
        if let cell = zoomCell, cell.binding == zoomBinding { return cell }
        return nil
    }
    func zoom(_ scale: CGFloat, point: CGPoint?, animated: Bool) {
        if let point = point { selectZoomTarget(at: point) }
        guard let cell = selectedZoomCell() ?? (point == nil && zoomBinding == nil ? currentCell() : nil) else { return }
        if scale <= 1 { cell.zoom.setZoomScale(1, animated: animated); return }
        let local = point.map { cell.zoom.convert($0, from: view) } ?? CGPoint(x: cell.zoom.bounds.midX, y: cell.zoom.bounds.midY)
        let rect = CGRect(x: local.x - cell.zoom.bounds.width / scale / 2, y: local.y - cell.zoom.bounds.height / scale / 2, width: cell.zoom.bounds.width / scale, height: cell.zoom.bounds.height / scale)
        cell.zoom.zoom(to: rect, animated: animated)
        zoomOrigin = cell.zoom.contentOffset
    }
    func panZoom(_ delta: CGPoint) {
        guard let cell = selectedZoomCell() else { return }
        cell.zoom.contentOffset = CGPoint(x: min(max(0, cell.zoom.contentSize.width - cell.zoom.bounds.width), max(0, zoomOrigin.x - delta.x * 2)), y: min(max(0, cell.zoom.contentSize.height - cell.zoom.bounds.height), max(0, zoomOrigin.y - delta.y * 2)))
    }
    var scrollRecognizer: UIPanGestureRecognizer { collection.panGestureRecognizer }
}

@MainActor final class ReaderPageCell: UICollectionViewCell, UIScrollViewDelegate {
    func setBackground(_ color: UIColor) {
        backgroundColor = color; contentView.backgroundColor = color
        for image in images { image.backgroundColor = color }
    }
    let zoom = UIScrollView()
    private let stack = UIStackView()
    private var images: [UIImageView] = []
    var pages: [Int?] = []
    private(set) var binding = UUID()
    var requests: [ReaderRequest] = []
    var onMagnify: (() -> Void)?
    var onRetry: (() -> Void)?
    private var failures: [UIView] = []
    private var quality: [Int: Int] = [:]
    override init(frame: CGRect) {
        super.init(frame: frame)
        zoom.minimumZoomScale = 1; zoom.maximumZoomScale = 4; zoom.delegate = self
        zoom.showsVerticalScrollIndicator = false; zoom.showsHorizontalScrollIndicator = false
        stack.axis = .horizontal; stack.distribution = .fillEqually
        zoom.addSubview(stack); contentView.addSubview(zoom)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override func prepareForReuse() { super.prepareForReuse(); cancel(); binding = UUID(); pages = []; onMagnify = nil; onRetry = nil }
    func cancel() { requests.forEach { $0.cancel() }; requests.removeAll() }
    func configure(pages: [Int?], gap: CGFloat) {
        cancel(); binding = UUID(); self.pages = pages
        zoom.setZoomScale(1, animated: false)
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        failures.removeAll(); quality = [:]
        images = pages.map { page in
            let panel = UIView()
            let image = UIImageView(); image.contentMode = .scaleAspectFit; image.backgroundColor = .systemBackground
            image.translatesAutoresizingMaskIntoConstraints = false; panel.addSubview(image)
            NSLayoutConstraint.activate([image.leadingAnchor.constraint(equalTo: panel.leadingAnchor), image.trailingAnchor.constraint(equalTo: panel.trailingAnchor), image.topAnchor.constraint(equalTo: panel.topAnchor), image.bottomAnchor.constraint(equalTo: panel.bottomAnchor)])
            let error = UIStackView(); error.axis = .vertical; error.spacing = 12; error.alignment = .center
            let label = UILabel(); label.text = NSLocalizedString("error_render", comment: ""); label.numberOfLines = 0; label.textAlignment = .center
            let button = UIButton(type: .system); button.setTitle(NSLocalizedString("retry", comment: ""), for: .normal)
            button.addTarget(self, action: #selector(retry), for: .touchUpInside)
            error.addArrangedSubview(label); error.addArrangedSubview(button)
            error.translatesAutoresizingMaskIntoConstraints = false; panel.addSubview(error); error.isHidden = true
            NSLayoutConstraint.activate([error.centerXAnchor.constraint(equalTo: panel.centerXAnchor), error.centerYAnchor.constraint(equalTo: panel.centerYAnchor), error.widthAnchor.constraint(lessThanOrEqualTo: panel.widthAnchor, multiplier: 0.9)])
            failures.append(error); stack.addArrangedSubview(panel)
            if page != nil { image.accessibilityLabel = NSLocalizedString("loading", comment: "") }
            return image
        }
        stack.spacing = gap
        setNeedsLayout()
    }
    @objc private func retry() { onRetry?() }
    func show(_ result: Result<UIImage, Error>, at position: Int) {
        guard images.indices.contains(position) else { return }
        switch result {
        case .success(let image):
            let pixels = (image.cgImage?.width ?? 0) * (image.cgImage?.height ?? 0)
            guard pixels >= quality[position, default: 0] else { return }; quality[position] = pixels; images[position].image = image; images[position].accessibilityLabel = nil; failures[position].isHidden = true
        case .failure: guard images[position].image == nil else { return }; failures[position].isHidden = false
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if zoom.bounds.size != contentView.bounds.size {
            zoom.setZoomScale(1, animated: false); zoom.frame = contentView.bounds; stack.frame = zoom.bounds; zoom.contentSize = stack.bounds.size
        } else if zoom.zoomScale == 1 { stack.frame = CGRect(origin: .zero, size: zoom.bounds.size); zoom.contentSize = zoom.bounds.size }
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { stack }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { onMagnify?() }
}
