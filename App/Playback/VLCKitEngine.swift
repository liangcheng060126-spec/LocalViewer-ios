import UIKit
import AVFoundation
import MobileVLCKit

@MainActor final class VLCKitEngine: NSObject, VideoEngineProtocol, VLCMediaPlayerDelegate {
    let kind: PlaybackEngineKind = .software
    private let player = VLCMediaPlayer(options: ["--no-video-title-show", "--avcodec-hw=none", "--no-stats", "--verbose=-1"])
    private let view = UIView()
    private(set) var phase: PlaybackPhase = .idle
    private var start: Int64 = 0
    private var intended = false
    private var desiredRate: Float = 1
    private var scale: VideoScale = .fit
    private var aspect: UnsafeMutablePointer<CChar>?
    var changed: (() -> Void)?
    var surface: UIView { view }
    var playerLayer: AVPlayerLayer? { nil }
    var position: Int64 { Int64(player.time.intValue) }
    var duration: Int64 { Int64(player.media?.length.intValue ?? 0) }
    var audioTracks: [MediaTrack] { tracks(names: player.audioTrackNames, indexes: player.audioTrackIndexes) }
    var subtitleTracks: [MediaTrack] { tracks(names: player.videoSubTitlesNames, indexes: player.videoSubTitlesIndexes) }
    var chapters: [MediaChapter] {
        (player.chapterDescriptions(ofTitle: player.currentTitleIndex) as? [[String: Any]] ?? []).enumerated().map { index, value in
            MediaChapter(id: index, title: value[VLCChapterDescriptionName] as? String ?? String(index + 1), milliseconds: (value[VLCChapterDescriptionTimeOffset] as? NSNumber)?.int64Value ?? 0)
        }
    }
    override init() { super.init(); view.backgroundColor = .black; player.drawable = view; player.delegate = self }
    private func tracks(names: [Any]?, indexes: [Any]?) -> [MediaTrack] {
        zip(names ?? [], indexes ?? []).compactMap { name, id in
            guard let number = id as? NSNumber else { return nil }; return MediaTrack(id: number.intValue, title: String(describing: name))
        }
    }
    func open(_ resource: PlaybackResource, start: Int64, rate: Float) async throws {
        stop(); guard resource.valid() else { throw PlaybackFailure.permission }
        self.start = start; desiredRate = rate
        let media = VLCMedia(url: resource.url)
        media.addOptions(["network-caching": 1500, "avcodec-hw": "none"])
        player.media = media; player.drawable = view; phase = .preparing; changed?()
    }
    func play() { intended = true; player.play() }
    func pause() { intended = false; player.pause(); phase = .paused; changed?() }
    func seek(_ milliseconds: Int64) { player.time = VLCTime(number: NSNumber(value: max(0, milliseconds))) }
    func setRate(_ rate: Float) { desiredRate = rate; player.rate = rate }
    func setVolume(_ volume: Float) { player.audio?.volume = Int32(min(100, max(0, volume * 100))) }
    func metadataSnapshot() -> (MusicTags, UIImage?) {
        guard let metadata = player.media?.metaData else { return (MusicTags(), nil) }
        return (MusicTags(title: metadata.title ?? "", artist: metadata.artist ?? "", album: metadata.album ?? "", track: Int(metadata.trackNumber)), metadata.artwork)
    }
    func setScale(_ scale: VideoScale) {
        self.scale = scale
        player.videoAspectRatio = nil; player.videoCropGeometry = nil
        if let aspect = aspect { free(aspect); self.aspect = nil }
        guard scale != .fit else { return }
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        aspect = strdup("\(Int(size.width)):\(Int(size.height))")
        if scale == .fill { player.videoCropGeometry = aspect } else { player.videoAspectRatio = aspect }
    }
    func selectAudio(_ id: Int) { player.currentAudioTrackIndex = Int32(id) }
    func selectSubtitle(_ id: Int) { player.currentVideoSubTitleIndex = Int32(id) }
    func addSubtitle(_ url: URL) throws {
        guard player.addPlaybackSlave(url, type: .subtitle, enforce: true) == 0 else { throw PlaybackFailure.codec }
    }
    func setSubtitleDelay(_ milliseconds: Int64) { player.currentVideoSubTitleDelay = Int(min(3_600_000, max(-3_600_000, milliseconds))) * 1000 }
    nonisolated func mediaPlayerStateChanged(_ notification: Notification) { Task { @MainActor [weak self] in self?.stateChanged() } }
    nonisolated func mediaPlayerTimeChanged(_ notification: Notification) { Task { @MainActor [weak self] in self?.changed?() } }
    private func stateChanged() {
        switch player.state {
        case .playing:
            if start > 0 { seek(start); start = 0 }
            player.rate = desiredRate; setScale(scale)
            if intended { phase = .playing } else { player.pause(); phase = .paused }
        case .paused: phase = .paused
        case .opening, .buffering: phase = .preparing
        case .ended: phase = .ended
        case .error: phase = .failed(.codec)
        default: break
        }
        changed?()
    }
    func stop() { intended = false; player.stop(); player.media = nil; phase = .idle }
    deinit { if let aspect = aspect { free(aspect) } }
}
