import Foundation
import Combine
import UIKit

@MainActor final class MediaSession: ObservableObject {
    let video: Bool
    let preferences: PlaybackPreferences
    @Published private(set) var queue = MusicQueue()
    @Published private(set) var engine: (any VideoEngineProtocol)?
    @Published private(set) var phase: PlaybackPhase = .idle
    @Published private(set) var position: Int64 = 0
    @Published private(set) var duration: Int64 = 0
    @Published private(set) var playIntent = false
    @Published private(set) var rate: Float = 1
    @Published private(set) var sleepTimer = SleepTimer()
    @Published var scale: VideoScale = .fit { didSet { engine?.setScale(scale) } }
    @Published var subtitle: SubtitleDocument?
    @Published var subtitleOffset: Int64 = 0 { didSet { (engine as? VLCKitEngine)?.setSubtitleDelay(subtitleOffset) } }
    @Published var subtitleCharset: TextCharset = .automatic
    @Published var artwork: UIImage?
    @Published var tags = MusicTags()
    @Published var notice: String?
    var resolve: ((PlaybackEntry, PlaybackEngineKind) async throws -> PlaybackResource)?
    var savedProgress: ((PlaybackEntry) async -> MediaProgress?)?
    var canPlay: (() -> Bool)?
    var activateAudio: (() throws -> Void)?
    var persist: ((PlaybackEntry, Int64, Int64) -> Void)?
    var didChange: (() -> Void)?
    var metadata: ((PlaybackEntry, PlaybackResource, MediaSession) async -> Void)?
    var storeQueue: ((MusicQueue) -> Void)?
    private var resource: PlaybackResource?
    private var loadTask: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var retry = NetworkPlaybackRetry()
    private var generation = 0
    private var switched = false
    private var requestedKind: PlaybackEngineKind = .system
    private var streamFailure: PlaybackFailure?
    private var lastSaved = 0.0
    private var handlingEnd = false
    private var subtitleLease: FilesLease?
    private var subtitleURL: URL?
    var current: PlaybackEntry? { queue.current }
    var active: Bool { current != nil }
    var relativePosition: Int64 { max(0, position - (current?.startMilliseconds ?? 0)) }
    var relativeDuration: Int64 { current?.durationLimit ?? max(0, duration - (current?.startMilliseconds ?? 0)) }
    var playing: Bool { phase == .playing }
    var engineKind: PlaybackEngineKind { engine?.kind ?? requestedKind }
    init(video: Bool, preferences: PlaybackPreferences) { self.video = video; self.preferences = preferences }
    func restore(_ queue: MusicQueue) { guard let queue = try? queue.validated() else { return }; self.queue = queue; if queue.current != nil { phase = .paused; tags = queue.current?.tags ?? MusicTags() } }
    func open(_ entries: [PlaybackEntry], start: String?) {
        var next = queue; next.replace(entries, start: start)
        guard let validated = try? next.validated() else { notice = "playback_open_failed"; return }
        save(); queue = validated; storeQueue?(queue); switched = false; subtitle = nil; subtitleURL = nil; subtitleLease = nil
        playIntent = canPlay?() ?? true; retry.reset(); begin()
    }
    func select(_ id: String) { guard queue.entries.contains(where: { $0.id == id }) else { return }; save(); queue.select(id); storeQueue?(queue); switched = false; retry.reset(); subtitle = nil; subtitleURL = nil; subtitleLease = nil; playIntent = true; begin() }
    func advance(_ direction: Int, automatic: Bool = false) {
        if let next = queue.neighbor(direction: direction, automatic: automatic) {
            if next.id == current?.id { seek(0); play() }
            else { select(next.id) }
        } else { pause(); phase = automatic ? .ended : .paused }
    }
    func append(_ entries: [PlaybackEntry]) { var next = queue; next.append(entries); guard let validated = try? next.validated() else { notice = "playback_open_failed"; return }; queue = validated; storeQueue?(queue) }
    func move(from: IndexSet, to: Int) { queue.move(from: from, to: to); storeQueue?(queue) }
    func remove(_ id: String) {
        let wasCurrent = current?.id == id; if wasCurrent { save() }
        queue.remove(id); storeQueue?(queue)
        if queue.entries.isEmpty { close() } else if wasCurrent { switched = false; begin() }
    }
    func setShuffle(_ enabled: Bool) { queue.setShuffle(enabled); storeQueue?(queue) }
    func setRepeat(_ mode: PlaybackRepeat) { queue.repeatMode = mode; storeQueue?(queue) }
    func play() {
        guard current != nil, canPlay?() ?? true else { return }
        do { try activateAudio?() } catch { phase = .failed(.permission); didChange?(); return }
        playIntent = true
        if engine == nil || isFailure { retry.reset(); begin(position: position > 0 ? position : nil) }
        else { engine?.play(); didChange?() }
    }
    private var isFailure: Bool { if case .failed = phase { return true }; return false }
    func pause() { playIntent = false; retry.reset(); engine?.pause(); phase = .paused; save(); didChange?() }
    func toggle() { playIntent ? pause() : play() }
    func setRate(_ value: Float) { rate = min(3, max(0.5, value)); engine?.setRate(rate); didChange?() }
    func volume(_ value: Float) { engine?.setVolume(value) }
    func seek(_ relative: Int64) {
        let target = max(0, min(relativeDuration > 0 ? relativeDuration : Int64.max / 2, relative))
        let start = current?.startMilliseconds ?? 0
        position = start + target; engine?.seek(position); save(); didChange?()
    }
    func switchEngine(_ choice: VideoEngineChoice) {
        preferences.set(video ? "video_engine" : "music_engine", choice.rawValue)
        switched = false; retry.reset(); if active { begin(position: position) }
    }
    func startSleep(minutes: Int) { sleepTimer.start(minutes: minutes, now: ProcessInfo.processInfo.systemUptime); ensureTicker() }
    func cancelSleep() { sleepTimer.cancel() }
    func importSubtitle(_ url: URL) {
        let lease = FilesLease(url)
        do {
            let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
            guard try handle.seekToEnd() <= 8 * 1024 * 1024 else { throw DocumentError.tooLarge }; try handle.seek(toOffset: 0)
            let data = try handle.readToEnd() ?? Data()
            let ext = url.pathExtension.lowercased()
            guard ["srt", "vtt", "ass", "ssa"].contains(ext) else { throw DocumentError.unsupported }
            // libass preserves ASS styles. AVPlayer receives bounded plain timed text.
            if let vlc = engine as? VLCKitEngine, ext == "ass" || ext == "ssa" {
                try vlc.addSubtitle(url); vlc.setSubtitleDelay(subtitleOffset); subtitle = nil
            } else { subtitle = try SubtitleParser.parse(data, filename: url.lastPathComponent, charset: subtitleCharset); engine?.selectSubtitle(-1) }
            subtitleLease = lease; subtitleURL = url
        } catch { notice = "playback_subtitle_failed" }
    }
    func reparseSubtitle() { if let url = subtitleURL { importSubtitle(url) } }
    func clearSubtitle() { subtitle = nil; subtitleURL = nil; subtitleLease = nil; engine?.selectSubtitle(-1) }
    private func begin(position override: Int64? = nil, kind forced: PlaybackEngineKind? = nil) {
        guard let current = current, let resolve = resolve else { return }
        generation += 1; let token = generation
        loadTask?.cancel(); engine?.changed = nil; engine?.stop(); engine = nil; resource?.close(); resource = nil
        streamFailure = nil; phase = .preparing; handlingEnd = false; artwork = nil; tags = current.tags
        self.position = max(0, override ?? current.startMilliseconds); duration = current.endMilliseconds ?? 0
        let kind = forced ?? PlaybackRouter.engine(filename: current.item.location.relativePath, preference: preferences.engine(video: video))
        requestedKind = kind
        RuntimeDiagnostics.shared.record(subsystem: .playback, protocolKind: kind == .system ? .avplayer : .vlckit,
                                         action: .open, phase: .validate, outcome: .ok)
        loadTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let saved = await self.savedProgress?(current)
                guard self.generation == token, !Task.isCancelled else { return }
                let savedPosition = current.resumePosition(saved: saved, enabled: self.preferences.bool(self.video ? "video_resume" : "music_resume"), permitted: saved != nil, percent: self.preferences.int("video_completion"))
                let initial = max(current.startMilliseconds, override ?? savedPosition)
                let start = current.endMilliseconds.map { initial < $0 ? initial : current.startMilliseconds } ?? initial
                self.position = start; self.duration = current.endMilliseconds ?? saved?.durationMilliseconds ?? 0
                let resource = try await resolve(current, kind)
                guard self.generation == token, !Task.isCancelled else { resource.close(); return }
                self.resource = resource
                resource.failure = { [weak self] error in guard let self = self, self.generation == token else { return }; self.streamFailure = PlaybackErrors.failure(error); self.failed(self.streamFailure!) }
                let engine: any VideoEngineProtocol = kind == .system ? AVPlayerEngine(toneMapToSDR: self.video && self.preferences.int("video_tone_mapper") != 0) : VLCKitEngine()
                self.engine = engine
                engine.changed = { [weak self] in guard let self = self, self.generation == token else { return }; self.engineChanged() }
                try await engine.open(resource, start: start, rate: self.rate)
                guard self.generation == token, !Task.isCancelled else { return }
                engine.setScale(self.scale); engine.setVolume(Float(self.preferences.int(self.video ? "video_volume" : "music_volume")) / 100)
                if self.playIntent, self.canPlay?() ?? true { engine.play() } else { self.playIntent = false; engine.pause() }
                if let subtitleURL = self.subtitleURL { self.importSubtitle(subtitleURL) }
                RuntimeDiagnostics.shared.record(subsystem: .playback, protocolKind: kind == .system ? .avplayer : .vlckit,
                                                 action: .open, phase: .complete, outcome: .ok)
                self.ensureTicker(); self.didChange?()
                await self.metadata?(current, resource, self)
            } catch {
                guard self.generation == token, !Task.isCancelled else { return }
                let diagnostic = DiagnosticError.classify(error)
                RuntimeDiagnostics.shared.record(subsystem: .playback, protocolKind: kind == .system ? .avplayer : .vlckit,
                                                 action: .open, phase: diagnostic.phase, outcome: diagnostic.outcome,
                                                 failureCode: diagnostic.failureCode, httpStatus: diagnostic.httpStatus, osErrorCode: diagnostic.osErrorCode, detailCode: diagnostic.detailCode)
                self.failed(PlaybackErrors.failure(error))
            }
        }
        ensureTicker()
    }
    private func engineChanged() {
        guard let engine = engine else { return }
        if engine.position > 0 { position = engine.position }
        duration = min(MusicQueue.maximumMilliseconds, max(engine.duration, current?.endMilliseconds ?? 0))
        if case .failed(let failure) = engine.phase { failed(streamFailure ?? failure); return }
        if isFailure, engine.phase != .playing { return }
        let previousPhase = phase
        phase = engine.phase
        if phase == .playing {
            if previousPhase != .playing {
                RuntimeDiagnostics.shared.record(subsystem: .playback, protocolKind: engine.kind == .system ? .avplayer : .vlckit,
                                                 action: .play, phase: .decode, outcome: .ok)
            }
            retry.reset()
        }
        if phase == .ended || (playing && current?.endMilliseconds.map { position >= $0 } == true) {
            guard !handlingEnd else { return }; handlingEnd = true; save(); advance(1, automatic: true)
        }
        didChange?()
    }
    private func failed(_ failure: PlaybackFailure) {
        guard current != nil else { return }
        RuntimeDiagnostics.shared.record(subsystem: .playback, protocolKind: engineKind == .system ? .avplayer : .vlckit,
                                         action: .play, phase: failure == .codec ? .decode : .complete,
                                         outcome: failure == .cancelled ? .cancelled : .fail, failureCode: DiagnosticFailureCode(failure),
                                         detailCode: failure == .codec ? .codecUnsupported : .none)
        if let fallback = PlaybackRouter.fallback(from: engineKind, failure: failure, preference: preferences.engine(video: video), alreadySwitched: switched) {
            RuntimeDiagnostics.shared.record(subsystem: .playback, protocolKind: fallback == .software ? .vlckit : .avplayer,
                                             action: .fallback, phase: .decode, outcome: .fallback, failureCode: DiagnosticFailureCode(failure),
                                             detailCode: fallback == .software ? .vlcFallback : .systemFallback)
            switched = true; begin(position: position, kind: fallback); return
        }
        phase = .failed(failure)
        _ = retry.update(failure: failure, now: ProcessInfo.processInfo.systemUptime, active: true, playIntent: playIntent)
        ensureTicker(); didChange?()
    }
    private func ensureTicker() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                guard let self = self, self.active else { return }
                self.tick()
            }
        }
    }
    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if resource?.valid() == false { pause(); phase = .failed(.permission); resource?.close(); return }
        if sleepTimer.expired(now: now) { pause() }
        switch retry.tick(now: now, active: active, playIntent: playIntent, playing: playing, idleWithError: isFailure) {
        case .prepare: begin(position: position, kind: engineKind)
        case .pause:
            playIntent = false; generation += 1; loadTask?.cancel(); loadTask = nil
            engine?.changed = nil; engine?.stop(); engine = nil; resource?.close(); resource = nil
            phase = .failed(.timeout); save(); didChange?()
        default: break
        }
        if playing, now - lastSaved >= 5 { save(); lastSaved = now }
        if sleepTimer.deadline != nil { objectWillChange.send() }
    }
    func save() { if let current = current { persist?(current, max(0, position), duration) } }
    func close() {
        save(); playIntent = false; generation += 1; loadTask?.cancel(); loadTask = nil; ticker?.cancel(); ticker = nil
        retry.reset(); sleepTimer.cancel(); engine?.changed = nil; engine?.stop(); engine = nil; resource?.close(); resource = nil
        subtitleLease = nil; subtitleURL = nil; subtitle = nil; queue.clear(); storeQueue?(queue); phase = .idle; position = 0; duration = 0; artwork = nil; didChange?()
    }
}
