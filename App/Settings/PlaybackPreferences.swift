import Foundation
import Combine

@MainActor final class PlaybackPreferences: ObservableObject {
    private let store: UserDefaults
    @Published private(set) var revision = 0
    static let videoDefaults: [String: Any] = [
        "video_engine": "automatic", "video_hold_rate": 200, "video_hold_safe": 10,
        "video_episode_swipe": "shortVideos", "video_episode_minutes": 3,
        "video_resume": true, "video_background": true, "video_volume": 100,
        "video_completion": 95, "video_pip": true, "video_tone_mapper": 0
    ]
    static let musicDefaults: [String: Any] = [
        "music_engine": "automatic", "music_resume": true, "music_background": true,
        "music_pause_video": true, "music_show_reader": false, "music_volume": 100,
        "music_sleep_minutes": 30, "music_server_artwork": true
    ]
    init(store: UserDefaults = .standard) { self.store = store; store.register(defaults: Self.videoDefaults.merging(Self.musicDefaults) { first, _ in first }) }
    func bool(_ key: String) -> Bool { store.bool(forKey: key) }
    func reload() { revision += 1 }
    func int(_ key: String) -> Int { store.integer(forKey: key) }
    func string(_ key: String) -> String { store.string(forKey: key) ?? "" }
    func set(_ key: String, _ value: Any) { store.set(value, forKey: key); revision += 1 }
    func reset(video: Bool) { for (key, value) in video ? Self.videoDefaults : Self.musicDefaults { store.set(value, forKey: key) }; revision += 1 }
    func engine(video: Bool) -> VideoEngineChoice { VideoEngineChoice(rawValue: string(video ? "video_engine" : "music_engine")) ?? .automatic }
}
