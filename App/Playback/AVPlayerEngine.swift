import AVFoundation
import UIKit

@MainActor private final class AVPlaybackSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
@MainActor final class AVPlayerEngine: VideoEngineProtocol {
    let kind: PlaybackEngineKind = .system
    private let player = AVQueuePlayer()
    private let view = AVPlaybackSurface()
    private(set) var phase: PlaybackPhase = .idle
    private(set) var audioTracks: [MediaTrack] = [], subtitleTracks: [MediaTrack] = [], chapters: [MediaChapter] = []
    private var audible: AVMediaSelectionGroup?, legible: AVMediaSelectionGroup?
    private var observation: NSKeyValueObservation?
    private var timeToken: Any?
    private var endToken: NSObjectProtocol?
    private var stallToken: NSObjectProtocol?
    private var intended = false
    private var playbackRate: Float = 1
    private var generation = 0
    private let toneMapToSDR: Bool
    var changed: (() -> Void)?
    var surface: UIView { view }
    var playerLayer: AVPlayerLayer? { view.videoLayer }
    var position: Int64 { Self.milliseconds(player.currentTime()) }
    var duration: Int64 { Self.milliseconds(player.currentItem?.duration ?? .zero) }
    init(toneMapToSDR: Bool = false) { self.toneMapToSDR = toneMapToSDR; view.backgroundColor = .black; view.videoLayer.player = player; player.actionAtItemEnd = .pause }
    private static func milliseconds(_ time: CMTime) -> Int64 {
        let seconds = time.seconds
        return seconds.isFinite && seconds >= 0 && seconds < Double(Int64.max / 1000) ? Int64(seconds * 1000) : 0
    }
    func open(_ resource: PlaybackResource, start: Int64, rate: Float) async throws {
        stop(); generation += 1; let token = generation
        phase = .preparing; playbackRate = rate
        let asset = resource.asset()
        guard try await asset.load(.isPlayable), token == generation, resource.valid() else { throw PlaybackFailure.codec }
        let item = AVPlayerItem(asset: asset)
        if toneMapToSDR, let composition = try? await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset) {
            composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
            composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
            item.videoComposition = composition
        }
        guard token == generation else { throw CancellationError() }
        item.preferredForwardBufferDuration = 6
        player.insert(item, after: nil)
        observation = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard let self = self, self.generation == token else { return }
                if observed.status == .failed {
                    let status = observed.errorLog()?.events.last?.errorStatusCode
                    let diagnostic = DiagnosticError.classify(observed.error ?? PlaybackFailure.codec)
                    RuntimeDiagnostics.shared.record(subsystem: .playback, protocolKind: .avplayer, action: .play, phase: .decode,
                                                     outcome: diagnostic.outcome, failureCode: diagnostic.failureCode,
                                                     httpStatus: status, osErrorCode: diagnostic.osErrorCode, detailCode: diagnostic.detailCode)
                    self.phase = .failed(PlaybackErrors.failure(observed.error ?? PlaybackFailure.codec, httpStatus: status)); self.changed?()
                } else if observed.status == .readyToPlay, self.intended { self.play() }
            }
        }
        endToken = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in guard let self = self, self.generation == token else { return }; self.phase = .ended; self.changed?() }
        }
        stallToken = NotificationCenter.default.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, self.generation == token, self.intended else { return }
                self.phase = .failed(.network); self.changed?()
            }
        }
        timeToken = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, self.generation == token else { return }
                if self.player.timeControlStatus == .playing { self.phase = .playing }
                self.changed?()
            }
        }
        if start > 0 { _ = await player.seek(to: CMTime(value: start, timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) }
        guard token == generation else { throw CancellationError() }
        audible = try? await asset.loadMediaSelectionGroup(for: .audible)
        legible = try? await asset.loadMediaSelectionGroup(for: .legible)
        guard token == generation else { throw CancellationError() }
        audioTracks = (audible?.options ?? []).enumerated().map { MediaTrack(id: $0.offset, title: $0.element.displayName) }
        subtitleTracks = (legible?.options ?? []).enumerated().map { MediaTrack(id: $0.offset, title: $0.element.displayName) }
        if let groups = try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: Locale.preferredLanguages) {
            var loaded: [MediaChapter] = []
            for (index, group) in groups.enumerated() {
                let title = try? await group.items.first(where: { $0.commonKey == .commonKeyTitle })?.load(.stringValue)
                loaded.append(MediaChapter(id: index, title: title ?? String(index + 1), milliseconds: Self.milliseconds(group.timeRange.start)))
            }
            guard token == generation else { throw CancellationError() }; chapters = loaded
        }
        phase = .paused; changed?()
    }
    func play() { intended = true; player.playImmediately(atRate: playbackRate); phase = .preparing; changed?() }
    func pause() { intended = false; player.pause(); phase = .paused; changed?() }
    func seek(_ milliseconds: Int64) { player.seek(to: CMTime(value: max(0, milliseconds), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) }
    func setRate(_ rate: Float) { playbackRate = rate; if intended { player.rate = rate } }
    func setVolume(_ volume: Float) { player.volume = min(1, max(0, volume)) }
    func setScale(_ scale: VideoScale) { view.videoLayer.videoGravity = scale == .fit ? .resizeAspect : scale == .fill ? .resizeAspectFill : .resize }
    func selectAudio(_ id: Int) { if let group = audible, group.options.indices.contains(id) { player.currentItem?.select(group.options[id], in: group) } }
    func selectSubtitle(_ id: Int) { if let group = legible { player.currentItem?.select(group.options.indices.contains(id) ? group.options[id] : nil, in: group) } }
    func stop() {
        generation += 1; intended = false; player.pause(); observation = nil
        if let token = timeToken { player.removeTimeObserver(token) }; timeToken = nil
        if let token = endToken { NotificationCenter.default.removeObserver(token) }; endToken = nil
        if let token = stallToken { NotificationCenter.default.removeObserver(token) }; stallToken = nil
        player.removeAllItems(); audible = nil; legible = nil; audioTracks = []; subtitleTracks = []; chapters = []; phase = .idle
    }
}
