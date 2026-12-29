import Foundation

enum VideoEngineChoice: String, Codable, CaseIterable { case automatic, system, software }
enum PlaybackEngineKind: String, Codable { case system, software }
enum VideoScale: String, Codable, CaseIterable { case fit, fill, stretch }
enum PlaybackPhase: Equatable { case idle, preparing, playing, paused, ended, failed(PlaybackFailure) }
enum PlaybackFailure: String, Error, Codable { case network, timeout, http, missing, permission, authentication, range, codec, cancelled }
struct MediaServerHttpError: Error { let status: Int }
struct MediaTrack: Identifiable, Equatable { var id: Int; var title: String }
struct MediaChapter: Identifiable, Equatable { var id: Int; var title: String; var milliseconds: Int64 }
struct MusicTags: Codable, Equatable {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var track: Int = 0
}
struct PlaybackEntry: Identifiable, Codable, Equatable {
    var id: String
    var item: MediaItem
    var startMilliseconds: Int64 = 0
    var endMilliseconds: Int64?
    var tags = MusicTags()
    static func whole(_ item: MediaItem) -> PlaybackEntry {
        PlaybackEntry(id: item.id.sourceID.uuidString + ":" + item.id.objectID, item: item, tags: MusicTags(title: item.title))
    }
    var durationLimit: Int64? { endMilliseconds.map { max(0, $0 - startMilliseconds) } }
    func resumePosition(saved: MediaProgress?, enabled: Bool, permitted: Bool, percent: Int) -> Int64 {
        let start = max(0, startMilliseconds)
        if tags.track > 0, saved?.chapterID != id { return start }
        let absoluteDuration = endMilliseconds ?? saved?.durationMilliseconds ?? 0
        let duration = absoluteDuration > start ? absoluteDuration - start : 0
        let absolutePosition = saved?.playbackMilliseconds ?? 0
        let relative = absolutePosition > start ? absolutePosition - start : 0
        return start + VideoResumeRules.position(saved: relative, duration: duration, enabled: enabled, permitted: permitted, percent: percent)
    }
}
enum PlaybackRouter {
    static func engine(filename: String, codecs: [String] = [], preference: VideoEngineChoice = .automatic) -> PlaybackEngineKind {
        if preference == .system { return .system }
        if preference == .software { return .software }
        let suffix = (filename as NSString).pathExtension.lowercased()
        let extended: Set<String> = ["mkv", "flv", "avi", "ts", "mts", "m2ts", "rm", "rmvb", "wmv", "webm", "ogv", "ape", "wma", "dsf", "dff", "dts", "ac3", "eac3", "ogg", "opus"]
        let softCodecs: Set<String> = ["dts", "dts-hd", "ac3", "eac3", "truehd", "ass", "ssa", "pgs", "av1", "theora", "vorbis"]
        return extended.contains(suffix) || !softCodecs.isDisjoint(with: codecs.map { $0.lowercased() }) ? .software : .system
    }
    static func fallback(from current: PlaybackEngineKind, failure: PlaybackFailure, preference: VideoEngineChoice, alreadySwitched: Bool) -> PlaybackEngineKind? {
        guard preference == .automatic, !alreadySwitched, failure == .codec else { return nil }
        return current == .system ? .software : .system
    }
}
enum VideoResumeRules {
    static func completed(position: Int64, duration: Int64, percent: Int = 95) -> Bool {
        duration > 0 && Double(max(0, position)) / Double(duration) >= Double(min(100, max(50, percent))) / 100
    }
    static func position(saved: Int64?, duration: Int64, enabled: Bool, permitted: Bool, percent: Int = 95) -> Int64 {
        guard enabled, permitted, let saved = saved, saved > 0 else { return 0 }
        if duration > 0, completed(position: saved, duration: duration, percent: percent) { return 0 }
        return duration > 0 ? min(saved, max(0, duration - 1)) : saved
    }
}
enum PlaybackPrivacy {
    static func permits(_ item: MediaItem, policy: HistoryPolicy) -> Bool {
        guard !item.hidden, !item.trashed, policy.permits(item) else { return false }
        // Server items must also honor the media-specific switch.
        let category: HistoryCategory = item.kind == .video ? .videos : .music
        return policy.enabledMask & (1 << category.rawValue) != 0
    }
}
