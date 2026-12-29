import Foundation
import Combine
import AVFoundation
import UIKit

@MainActor final class PlaybackCoordinator: ObservableObject {
    let preferences = PlaybackPreferences()
    let music: MediaSession
    let video: MediaSession
    let metadata = MusicArtwork()
    let playlists = MusicPlaylistStore()
    lazy var videoController = VideoPlayerController(coordinator: self)
    @Published var showVideo = false
    @Published var showMusic = false
    @Published var mini: MiniPlayerState = .hidden
    private weak var model: AppModel?
    private var nowPlaying: NowPlayingService?
    private var observers: [NSObjectProtocol] = []
    private var queueURL: URL?
    private var interrupted: [Bool] = []
    private var pausedMusicForVideo = false
    private var opening: Task<Void, Never>?
    private var openGeneration = 0
    private var inBackground = false
    private var maintenance = false
    init() { music = MediaSession(video: false, preferences: preferences); video = MediaSession(video: true, preferences: preferences) }
    func connect(_ model: AppModel) {
        self.model = model
        queueURL = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("music-queue-v1.json")
        if let queueURL = queueURL, let data = try? Data(contentsOf: queueURL), data.count <= 16 * 1024 * 1024,
           let queue = try? JSONDecoder().decode(MusicQueue.self, from: data), queue.entries.count <= 20_000, Set(queue.entries.map(\.id)).count == queue.entries.count {
            music.restore(queue)
            if queue.current != nil { mini = .docked }
        }
        for session in [music, video] {
            session.activateAudio = { try AVAudioSession.sharedInstance().setActive(true) }
            session.resolve = { [weak self] entry, engine in guard let self = self else { throw PlaybackFailure.cancelled }; return try await self.resolve(entry, engine: engine) }
            session.savedProgress = { [weak model] entry in
                guard let index = model?.index else { return nil }
                let snapshot = await index.snapshot()
                let current = snapshot.externalItems.first { $0.id == entry.item.id } ?? entry.item
                guard PlaybackPrivacy.permits(current, policy: snapshot.historyPolicy) else { return nil }
                return snapshot.progress.first { $0.id == entry.item.id }?.progress
            }
            session.persist = { [weak self] entry, position, duration in self?.save(entry, position: position, duration: duration) }
            session.didChange = { [weak self] in self?.changed() }
            session.metadata = { [weak self] entry, resource, session in await self?.metadata.load(entry, resource: resource, into: session, workspace: self?.model?.network, allowServer: self?.preferences.bool("music_server_artwork") ?? false) }
        }
        music.canPlay = { [weak self] in guard let self = self else { return false }; return PlaybackFocusRules.musicMayPlay(videoActive: self.video.active, pauseForVideo: self.preferences.bool("music_pause_video"), background: self.inBackground, backgroundAllowed: self.preferences.bool("music_background")) }
        video.canPlay = { [weak self] in guard let self = self else { return false }; return PlaybackFocusRules.videoMayPlay(background: self.inBackground, backgroundAllowed: self.preferences.bool("video_background"), pictureInPicture: self.pictureInPictureActive) }
        music.storeQueue = { [weak self] queue in
            guard let self = self, !self.maintenance, let url = self.queueURL, self.model?.historyAuthorization.permitsQueue(queue) == true else { return }
            do { try LibraryJournal.write(queue, to: url) } catch { self.music.notice = "error_save" }
        }
        nowPlaying = NowPlayingService(coordinator: self)
        observeAudioSession()
    }
    var controlling: MediaSession? { video.active && (preferences.bool("music_pause_video") || !music.active) ? video : music.active ? music : nil }
    func open(_ item: MediaItem, siblings supplied: [MediaItem]? = nil) {
        guard let model = model else { return }
        openGeneration += 1; let token = openGeneration; opening?.cancel()
        if item.kind != .playlist {
            var values = supplied ?? model.media.filter { $0.id.sourceID == item.id.sourceID && ($0.sourceKind == .imported || $0.parent == item.parent) && $0.kind == item.kind && !$0.trashed && !$0.hidden }
            if !values.contains(where: { $0.id == item.id }) { values.append(item) }
            if supplied == nil { values.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
            start(values.map(PlaybackEntry.whole), selected: PlaybackEntry.whole(item).id, video: item.kind == .video)
            return
        }
        opening = Task { [weak self] in
            guard let self = self else { return }
            do {
                let entries = try await self.playlist(item)
                guard token == self.openGeneration, !Task.isCancelled else { return }
                self.start(entries, selected: entries.first?.id, video: entries.first?.item.kind == .video)
            } catch { if !Task.isCancelled { model.errorKey = "playback_open_failed" } }
        }
    }
    @discardableResult func openRemote(_ entry: RemoteEntry, siblings: [RemoteEntry], sourceID: UUID) -> Int? {
        guard let model = model else { return nil }
        do {
            try model.network.rememberPlayback(siblings.filter { [.video, .audio, .playlist].contains($0.kind) }, sourceID: sourceID)
            guard let source = model.network.sources.first(where: { $0.id == sourceID }) else { throw NetworkFailure.notFound }
            let item = try RemotePlaybackDescriptor(entry, sourceID: sourceID).item(source: source)
            let values = try siblings.filter { $0.kind == entry.kind }.map { try RemotePlaybackDescriptor($0, sourceID: sourceID).item(source: source) }
            open(item, siblings: values)
            return openGeneration
        } catch { model.errorKey = "playback_open_failed"; return nil }
    }
    func appendRemote(_ entries: [RemoteEntry], sourceID: UUID, kind: MediaKind, generation: Int) throws {
        guard generation == openGeneration, let model = model, let source = model.network.sources.first(where: { $0.id == sourceID }) else { return }
        let values = entries.filter { $0.kind == kind }
        try model.network.rememberPlayback(values, sourceID: sourceID)
        let queue = try values.map { PlaybackEntry.whole(try RemotePlaybackDescriptor($0, sourceID: sourceID).item(source: source)) }
        let session = kind == .video ? video : music
        if session.current?.item.id.sourceID == sourceID { session.append(queue) }
    }
    private func start(_ entries: [PlaybackEntry], selected: String?, video isVideo: Bool) {
        guard !entries.isEmpty else { return }
        do { try AVAudioSession.sharedInstance().setCategory(.playback, mode: isVideo ? .moviePlayback : .default, options: []); try AVAudioSession.sharedInstance().setActive(true) }
        catch { model?.errorKey = "playback_audio_session_failed"; return }
        if isVideo {
            if preferences.bool("music_pause_video"), music.playIntent { pausedMusicForVideo = true; music.pause() }
            video.open(entries, start: selected); showVideo = true
        } else { pausedMusicForVideo = false; videoController.stopPiP(); video.close(); showVideo = false; music.open(entries, start: selected); mini = .compact; showMusic = true }
    }
    func closeVideo() {
        videoController.stopPiP()
        video.close(); showVideo = false
        if pausedMusicForVideo { pausedMusicForVideo = false; music.play() }
    }
    func closeMusic() { music.close(); mini = .hidden; showMusic = false }
    func beginMaintenance() {
        maintenance = true; openGeneration += 1; opening?.cancel()
        closeVideo(); closeMusic()
    }
    func endMaintenance() { maintenance = false }
    func reloadQueue() {
        guard let queueURL = queueURL, let data = try? BackupArchive.read(queueURL), let queue = try? JSONDecoder().decode(MusicQueue.self, from: data).validated() else { return }
        music.restore(queue); mini = queue.current == nil ? .hidden : .docked
    }
    func playSaved(_ entries: [PlaybackEntry]) { start(entries, selected: entries.first?.id, video: false) }
    func openHistory(_ item: MediaItem) {
        if item.kind == .audio, let chapter = model?.catalog.progress.first(where: { $0.id == item.id })?.progress.chapterID,
           music.queue.entries.contains(where: { $0.id == chapter && $0.item.id == item.id }) {
            start(music.queue.entries, selected: chapter, video: false)
        } else { open(item) }
    }
    func changed() {
        if !music.active { mini = .hidden; showMusic = false }
        if !video.active { showVideo = false; videoController.stopPiP() }
        nowPlaying?.update(controlling)
        if video.active { videoController.attachPiP(); videoController.updateIdleTimer() }
        if controlling == nil { try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation]) }
        objectWillChange.send()
    }
    func background(_ background: Bool) {
        inBackground = background
        if background {
            if !preferences.bool("music_background") { music.pause() }
            if !preferences.bool("video_background"), !pictureInPictureActive { video.pause() }
        }
        changed()
    }
    var pictureInPictureActive = false
    func sourceChanged(_ id: UUID) {
        if music.current?.item.id.sourceID == id { closeMusic() }
        if video.current?.item.id.sourceID == id { closeVideo() }
    }
    private func resolve(_ entry: PlaybackEntry, engine: PlaybackEngineKind) async throws -> PlaybackResource {
        guard let model = model else { throw PlaybackFailure.cancelled }
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: entry.item.kind == .video ? .moviePlayback : .default, options: [])
        try AVAudioSession.sharedInstance().setActive(true)
        if let descriptor = model.network.playbackDescriptor(entry.item.id), let source = model.network.sources.first(where: { $0.id == entry.item.id.sourceID }) {
            let provider = try model.network.provider(source.id)
            let effective = await provider.source
            let remote = descriptor.entry
            let stat = try await provider.stat(remote)
            let valid: () -> Bool = { [weak model] in model?.network.sources.contains(where: { $0.id == source.id && $0.revision == source.revision && $0.accountReference == source.accountReference }) == true }
            guard valid() else { throw NetworkFailure.changed }
            let hls = (remote.path as NSString).pathExtension.lowercased() == "m3u8"
            if engine == .system, !hls {
                let loader = PlaybackResourceLoader(provider: provider, entry: remote, stat: stat)
                return PlaybackResource(url: URL(string: "localviewer-media://resource")!, loader: loader, valid: valid)
            }
            let bridge = PlaybackHTTPBridge(provider: provider, entry: remote, stat: stat, source: effective, credentials: try model.network.credentials.load(source.id))
            do { return PlaybackResource(url: try await bridge.start(), bridge: bridge, valid: valid) }
            catch { bridge.stop(); throw error }
        }
        let (url, lease) = try await model.resolve(entry.item)
        return PlaybackResource(url: url, lease: lease)
    }
    private func playlist(_ item: MediaItem) async throws -> [PlaybackEntry] {
        guard let model = model else { throw PlaybackFailure.cancelled }
        let data: Data
        if let descriptor = model.network.playbackDescriptor(item.id) {
            let provider = try model.network.provider(item.id.sourceID)
            let stat = try await provider.stat(descriptor.entry)
            guard stat.size > 0, stat.size <= PlaylistParser.maxBytes else { throw DocumentError.tooLarge }
            data = try await provider.read(descriptor.entry, range: 0..<stat.size, validator: stat.validator)
        } else {
            let (url, lease) = try await model.resolve(item); defer { withExtendedLifetime(lease) {} }
            let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
            guard try handle.seekToEnd() <= PlaylistParser.maxBytes else { throw DocumentError.tooLarge }; try handle.seek(toOffset: 0)
            data = try handle.readToEnd() ?? Data()
        }
        let parsed = try PlaylistParser.parse(data, filename: item.location.relativePath)
        if parsed.hls { var media = item; media.kind = .video; return [.whole(media)] }
        guard !parsed.entries.isEmpty else { throw DocumentError.empty }
        var candidates = model.media
        if let source = model.network.sources.first(where: { $0.id == item.id.sourceID }) {
            let provider = try model.network.provider(source.id)
            let page = try await provider.list(item.parent, query: "", sort: .name)
            try model.network.rememberPlayback(page.entries.filter { [.audio, .video, .playlist].contains($0.kind) }, sourceID: source.id)
            candidates += model.network.playbackItems
        }
        return try parsed.entries.enumerated().map { index, reference in
            let candidate: MediaItem
            if let target = URL(string: reference.path), target.scheme != nil {
                // URL references may use an already configured WebDAV source;
                // the playlist never grants a new origin or persists a token URL.
                guard target.query == nil, target.fragment == nil,
                      let source = model.network.sources.first(where: { source in
                          guard source.kind == .webDAV, let base = try? source.baseURL else { return false }
                          return NetworkPolicy.authenticationScope(target, base: base)
                      }) else { throw NetworkFailure.approvalRequired }
                try NetworkPolicy.validate(target, allowHTTP: source.allowHTTP)
                let base = try source.baseURL
                let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
                guard target.path.hasPrefix(prefix) else { throw NetworkFailure.approvalRequired }
                let path = try ResourceLocation.normalized(String(target.path.dropFirst(prefix.count)))
                let kind = MediaKind.classify(path)
                guard [.audio, .video].contains(kind) else { throw DocumentError.unsupported }
                let remote = RemoteEntry(id: path, title: reference.title.isEmpty ? target.lastPathComponent : reference.title, path: path, kind: kind)
                try model.network.rememberPlayback([remote], sourceID: source.id)
                candidate = try RemotePlaybackDescriptor(remote, sourceID: source.id).item(source: source)
            } else {
                let path = try ResourceLocation.normalized([item.parent, reference.path].filter { !$0.isEmpty }.joined(separator: "/"))
                let found = candidates.first { $0.id.sourceID == item.id.sourceID && $0.location.relativePath == path && [.audio, .video].contains($0.kind) }
                    ?? (item.sourceKind == .imported ? candidates.first { $0.sourceKind == .imported && $0.location.relativePath == reference.path && [.audio, .video].contains($0.kind) } : nil)
                guard let found = found else { throw DocumentError.unavailable }; candidate = found
            }
            let base = PlaybackEntry.whole(candidate)
            let id = reference.track > 0 ? base.id + "#cue:\(reference.track):\(reference.startMilliseconds)" : base.id + "#playlist:\(item.id.objectID):\(index)"
            return PlaybackEntry(id: id, item: candidate,
                startMilliseconds: reference.startMilliseconds, endMilliseconds: reference.endMilliseconds,
                tags: MusicTags(title: reference.title.isEmpty ? candidate.title : reference.title, artist: reference.artist, album: reference.album, track: reference.track))
        }
    }
    private func save(_ entry: PlaybackEntry, position: Int64, duration: Int64) {
        guard !maintenance, let model = model, let index = model.index else { return }
        guard let current = model.media.first(where: { $0.id == entry.item.id }) else { return }
        Task {
            do { try await index.savePlayback(current, progress: MediaProgress(chapterID: entry.id, playbackMilliseconds: position, durationMilliseconds: duration)); await model.refresh() }
            catch { model.errorKey = "error_save" }
        }
    }
    private func observeAudioSession() {
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor in
                guard let self = self, let raw = raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                if type == .began { self.interrupted = [self.music.playIntent, self.video.playIntent]; self.music.pause(); self.video.pause() }
                else if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume), self.interrupted.count == 2 {
                    if self.interrupted[0] { self.music.play() }; if self.interrupted[1] { self.video.play() }; self.interrupted = []
                }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.music.pause(); self?.video.pause() } }
        })
    }
}
