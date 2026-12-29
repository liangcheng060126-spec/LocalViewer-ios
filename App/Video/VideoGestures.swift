import SwiftUI
import UIKit
import MediaPlayer

@MainActor struct VideoGestures: UIViewRepresentable {
    let session: MediaSession
    let controller: VideoPlayerController
    let close: () -> Void
    func makeCoordinator() -> Handler { Handler(session: session, controller: controller, close: close) }
    func makeUIView(context: Context) -> UIView {
        let view = UIView(); view.backgroundColor = .clear
        context.coordinator.install(view); return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
    @MainActor final class Handler: NSObject, UIGestureRecognizerDelegate {
        let session: MediaSession
        let controller: VideoPlayerController
        let close: () -> Void
        let volume = MPVolumeView(frame: CGRect(x: -100, y: -100, width: 1, height: 1))
        private var startPosition: Int64 = 0
        private var startBrightness: CGFloat = 0
        private var startVolume: Float = 0
        private var initialRate: Float?
        private var x: Double = 0.5
        private var fingers = 1
        private var action: VideoGestureAction = .none
        init(session: MediaSession, controller: VideoPlayerController, close: @escaping () -> Void) { self.session = session; self.controller = controller; self.close = close }
        func install(_ view: UIView) {
            let single = UITapGestureRecognizer(target: self, action: #selector(tap))
            let double = UITapGestureRecognizer(target: self, action: #selector(doubleTap)); double.numberOfTapsRequired = 2
            let two = UITapGestureRecognizer(target: self, action: #selector(twoTap)); two.numberOfTouchesRequired = 2
            single.require(toFail: double); single.require(toFail: two)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(drag)); pan.maximumNumberOfTouches = 2
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(hold)); hold.minimumPressDuration = 0.45
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch))
            for recognizer in [single, double, two, pan, hold, pinch] { recognizer.delegate = self; view.addGestureRecognizer(recognizer) }
            // Keep the system volume control in the view hierarchy for route-aware writes.
            volume.alpha = 0.01; view.addSubview(volume)
        }
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let view = gesture.view else { return false }
            if gesture is UILongPressGestureRecognizer {
                let point = gesture.location(in: view)
                return session.playIntent && session.preferences.int("video_hold_rate") > 0 && VideoGestureRules.holdAllowed(x: point.x / max(1, view.bounds.width), y: point.y / max(1, view.bounds.height), safePercent: session.preferences.int("video_hold_safe"))
            }
            return true
        }
        @objc private func tap() { controller.tap() }
        @objc private func doubleTap() { close() }
        @objc private func twoTap() { session.toggle(); controller.showHUD() }
        @objc private func pinch(_ recognizer: UIPinchGestureRecognizer) {
            if recognizer.state == .ended { session.scale = recognizer.scale > 1 ? .fill : .fit }
        }
        @objc private func hold(_ recognizer: UILongPressGestureRecognizer) {
            if recognizer.state == .began { initialRate = session.rate; session.setRate(Float(session.preferences.int("video_hold_rate")) / 100); controller.gestureLabel = String(format: "%.2g×", session.rate) }
            else if [.ended, .cancelled, .failed].contains(recognizer.state), let rate = initialRate { session.setRate(rate); initialRate = nil; controller.gestureLabel = nil }
        }
        @objc private func drag(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let delta = recognizer.translation(in: view)
            if recognizer.state == .began {
                let origin = recognizer.location(in: view)
                x = origin.x / max(1, view.bounds.width); fingers = recognizer.numberOfTouches
                startPosition = session.relativePosition; startBrightness = UIScreen.main.brightness
                startVolume = volume.subviews.compactMap { $0 as? UISlider }.first?.value ?? 0.5; action = .none
            }
            if recognizer.state == .changed {
                if action == .none {
                    action = VideoGestureRules.drag(x: x, dx: delta.x, dy: delta.y, fingers: fingers, duration: session.relativeDuration,
                        mode: EpisodeSwipeMode(rawValue: session.preferences.string("video_episode_swipe")) ?? .shortVideos, minutes: session.preferences.int("video_episode_minutes"))
                }
                switch action {
                case .seek: controller.gesturePreview = VideoGestureRules.seek(position: startPosition, dx: delta.x, width: view.bounds.width, duration: session.relativeDuration)
                case .brightness:
                    let value = min(1, max(0.02, startBrightness - delta.y / max(1, view.bounds.height)))
                    UIScreen.main.brightness = value; controller.gestureLabel = NSLocalizedString("playback_brightness", comment: "") + " \(Int(value * 100))%"
                case .volume:
                    let value = min(1, max(0, startVolume - Float(delta.y / max(1, view.bounds.height))))
                    if let slider = volume.subviews.compactMap({ $0 as? UISlider }).first { slider.value = value; slider.sendActions(for: .valueChanged) }
                    controller.gestureLabel = NSLocalizedString("playback_volume", comment: "") + " \(Int(value * 100))%"
                default: break
                }
            }
            if recognizer.state == .ended {
                switch action {
                case .seek: if let preview = controller.gesturePreview { session.seek(preview) }
                case .next: session.advance(1)
                case .previous: session.advance(-1)
                case .pictureInPicture: controller.startPiP()
                case .rotate: controller.rotate()
                default: break
                }
            }
            if [.ended, .cancelled, .failed].contains(recognizer.state) { controller.gesturePreview = nil; controller.gestureLabel = nil; action = .none }
        }
    }
}
