import AVKit
import UIKit
import Combine

@MainActor final class VideoPlayerController: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    private weak var coordinator: PlaybackCoordinator?
    private var pip: AVPictureInPictureController?
    private var attachedLayer: AVPlayerLayer?
    @Published var hud = true
    @Published var gesturePreview: Int64?
    @Published var gestureLabel: String?
    @Published var canPiP = false
    private var hideTask: Task<Void, Never>?
    private var pipObservation: NSKeyValueObservation?
    private var brightness: CGFloat?
    private var previousIdleTimer: Bool?
    init(coordinator: PlaybackCoordinator) { self.coordinator = coordinator }
    func appear() {
        if brightness == nil { brightness = UIScreen.main.brightness }
        if previousIdleTimer == nil { previousIdleTimer = UIApplication.shared.isIdleTimerDisabled }
        attachPiP(); updateIdleTimer(); showHUD()
    }
    func updateIdleTimer() {
        guard let previous = previousIdleTimer else { return }
        UIApplication.shared.isIdleTimerDisabled = coordinator?.showVideo == true && coordinator?.video.playIntent == true ? true : previous
    }
    func disappear() {
        if let brightness = brightness { UIScreen.main.brightness = brightness }; brightness = nil
        if let previous = previousIdleTimer { UIApplication.shared.isIdleTimerDisabled = previous }; previousIdleTimer = nil
        hideTask?.cancel()
    }
    func showHUD() {
        hud = true; hideTask?.cancel()
        hideTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { return }
            if self?.coordinator?.video.playing == true { self?.hud = false }
        }
    }
    func tap() { if hud { hud = false; hideTask?.cancel() } else { showHUD() } }
    func attachPiP() {
        guard let coordinator = coordinator else { return }
        pip?.canStartPictureInPictureAutomaticallyFromInline = coordinator.preferences.bool("video_pip")
        if !coordinator.preferences.bool("video_pip") {
            if coordinator.pictureInPictureActive { coordinator.showVideo = true }; stopPiP(); return
        }
        guard attachedLayer !== coordinator.video.engine?.playerLayer || pip == nil else { return }
        if coordinator.pictureInPictureActive { coordinator.showVideo = true }
        pip?.stopPictureInPicture(); pip = nil; canPiP = false; attachedLayer = coordinator.video.engine?.playerLayer
        guard coordinator.preferences.bool("video_pip"), let layer = attachedLayer, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let controller = AVPictureInPictureController(playerLayer: layer)
        controller?.delegate = self; controller?.canStartPictureInPictureAutomaticallyFromInline = true; pip = controller
        pipObservation = controller?.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] value, _ in
            Task { @MainActor in self?.canPiP = value.isPictureInPicturePossible }
        }
    }
    func stopPiP() {
        pip?.delegate = nil; pip?.stopPictureInPicture(); pip = nil; attachedLayer = nil; pipObservation = nil; canPiP = false
        coordinator?.pictureInPictureActive = false
    }
    func startPiP() {
        attachPiP()
        guard let pip = pip, pip.isPictureInPicturePossible, coordinator?.preferences.bool("video_pip") == true else { coordinator?.video.notice = "playback_pip_unavailable"; return }
        pip.startPictureInPicture()
    }
    func rotate() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) else { return }
        let landscape = scene.interfaceOrientation.isLandscape
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: landscape ? .portrait : .landscapeRight)) { [weak self] _ in Task { @MainActor in self?.coordinator?.video.notice = "playback_rotation_failed" } }
    }
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in self?.coordinator?.pictureInPictureActive = true; self?.coordinator?.showVideo = false }
    }
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            guard let coordinator = self?.coordinator else { return }; coordinator.pictureInPictureActive = false
            if !coordinator.showVideo { coordinator.closeVideo() }
        }
    }
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        Task { @MainActor [weak self] in self?.coordinator?.showVideo = true; completionHandler(self?.coordinator != nil) }
    }
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor [weak self] in self?.coordinator?.video.notice = "playback_pip_unavailable" }
    }
}
