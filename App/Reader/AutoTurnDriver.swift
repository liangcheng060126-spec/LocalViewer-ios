import Foundation
import UIKit
import QuartzCore
import Combine

@MainActor private final class DisplayLinkProxy: NSObject {
    weak var owner: AutoTurnDriver?
    @objc func tick(_ link: CADisplayLink) {
        guard let owner = owner else { link.invalidate(); return }
        owner.tick(link.timestamp)
    }
}

@MainActor final class AutoTurnDriver: ObservableObject {
    private let session: ReaderSession
    private var machine = AutoTurnMachine()
    private var link: CADisplayLink?
    private var proxy: DisplayLinkProxy?
    private var collapseTask: Task<Void, Never>?
    private var priorIdleTimer: Bool?
    @Published private(set) var active = false
    @Published private(set) var collapsed = false
    @Published private(set) var position = 0.0
    @Published private(set) var mode: AutoTurnMode = .page
    var playing: Bool { machine.state == .playing }
    init(session: ReaderSession) { self.session = session; position = session.preferences.position }
    func attach() { session.stopAction = { [weak self] in self?.stop() } }
    func begin(at point: CGPoint) {
        guard !active, session.ready, session.canvasReady, session.currentDecoded, !session.currentRenderFailed else { return }
        let action = ReaderRules.tap(x: Double(point.x / max(1, session.viewport.width)), y: Double(point.y / max(1, session.viewport.height)), horizontal: session.horizontal, rtl: session.rtl)
        mode = session.autoMode; position = session.preferences.position
        machine.begin(kind: session.book.kind, mode: mode, forward: action != .previous, position: position)
        if mode == .scroll { session.prepareTextScroll() }
        priorIdleTimer = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        session.menuVisible = false; active = true; collapsed = false
        if playing { startLink(); scheduleCollapse() }
    }
    func release() {
        guard active else { return }; machine.release(); startLink(); scheduleCollapse()
        session.resetGestureAction?()
    }
    func select(_ value: AutoTurnMode) {
        guard active, session.book.kind != .pdf else { return }
        machine.select(value); mode = value; session.preferences.remember(value, kind: session.book.kind)
        if value == .scroll { session.prepareTextScroll() }
    }
    func speed(_ value: Double) {
        position = ReaderRules.clamp(value); machine.position = position; session.preferences.position = position
        if active { collapsed = false }
    }
    private func startLink() {
        guard link == nil else { return }
        let proxy = DisplayLinkProxy(); proxy.owner = self
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common); self.proxy = proxy; self.link = link
    }
    func tick(_ timestamp: Double) {
        if session.currentRenderFailed { stop(); return }
        let unit: CGFloat = session.book.kind == .text ? session.lineHeight : (session.horizontal ? session.viewport.width : session.viewport.height) * 0.9
        switch machine.frame(timestamp: timestamp, distanceUnit: Double(unit), ready: session.ready && session.canvasReady && session.currentDecoded) {
        case .none: break
        case .page(let direction): if !session.turn(direction) { stop() }
        case .scroll(let distance): if !session.scroll(distance) { stop() }
        }
    }
    func stop() {
        link?.invalidate(); link = nil; proxy = nil
        collapseTask?.cancel(); collapseTask = nil
        machine.stop(); active = false; collapsed = false
        if let old = priorIdleTimer { UIApplication.shared.isIdleTimerDisabled = old; priorIdleTimer = nil }
        session.resetGestureAction?()
    }
    func panelTouching() { collapseTask?.cancel(); collapseTask = nil; collapsed = false }
    func expand() { collapsed = false; scheduleCollapse() }
    func scheduleCollapse() {
        collapseTask?.cancel()
        guard playing else { return }
        collapseTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            guard let self = self, self.active else { return }; self.collapsed = true
        }
    }
}
