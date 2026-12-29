import Foundation

enum EpisodeSwipeMode: String, Codable, CaseIterable { case disabled, shortVideos, all }
enum VideoGestureAction: Equatable { case none, brightness, volume, seek, previous, next, pictureInPicture, rotate }
enum VideoGestureRules {
    static let holdRates = [0, 50, 75, 100, 125, 150, 175, 200, 225, 250, 275, 300]
    static func episodeAllowed(mode: EpisodeSwipeMode, duration: Int64, minutes: Int) -> Bool {
        mode == .all || (mode == .shortVideos && duration > 0 && duration <= Int64(min(180, max(1, minutes))) * 60_000)
    }
    static func drag(x: Double, dx: Double, dy: Double, fingers: Int, duration: Int64, mode: EpisodeSwipeMode, minutes: Int) -> VideoGestureAction {
        if abs(dx) < 12, abs(dy) < 12 { return .none }
        if fingers >= 2 { return abs(dy) >= 36 && abs(dy) > abs(dx) * 1.5 ? (dy > 0 ? .pictureInPicture : .rotate) : .none }
        if abs(dx) > abs(dy) { return .seek }
        if x < 0.25 { return .brightness }
        if x > 0.75 { return .volume }
        guard abs(dy) >= 36, episodeAllowed(mode: mode, duration: duration, minutes: minutes) else { return .none }
        return dy < 0 ? .next : .previous
    }
    static func seek(position: Int64, dx: Double, width: Double, duration: Int64) -> Int64 {
        guard dx.isFinite, width.isFinite, width > 0, duration > 0 else { return max(0, position) }
        let window = duration > 20 * 60_000 ? 240_000.0 : 120_000.0
        return Int64(min(Double(duration), max(0, Double(position) + dx / width * window)))
    }
    static func holdAllowed(x: Double, y: Double, safePercent: Int) -> Bool {
        let inset = Double(min(40, max(0, safePercent))) / 100
        return x >= inset && x <= 1 - inset && y >= inset && y <= 1 - inset
    }
}
enum MiniPlayerState: String, Codable { case hidden, compact, docked, expanded }
enum MiniPlayerRules {
    static func drag(state: MiniPlayerState, dx: Double, dy: Double, width: Double) -> MiniPlayerState {
        if width > 0, abs(dx) > width * 0.3 { return dx < 0 ? .hidden : .docked }
        if dy < -36 { return .expanded }
        if dy > 36 { return .compact }
        return state
    }
    static func readerPlacement(state: MiniPlayerState, readerOpen: Bool, showInReader: Bool) -> MiniPlayerState {
        guard state != .hidden, readerOpen else { return state }
        return showInReader ? .docked : .hidden
    }
}
enum PlaybackFocusRules {
    static func musicMayPlay(videoActive: Bool, pauseForVideo: Bool, background: Bool, backgroundAllowed: Bool) -> Bool {
        !(videoActive && pauseForVideo) && (!background || backgroundAllowed)
    }
    static func videoMayPlay(background: Bool, backgroundAllowed: Bool, pictureInPicture: Bool) -> Bool {
        !background || backgroundAllowed || pictureInPicture
    }
}
