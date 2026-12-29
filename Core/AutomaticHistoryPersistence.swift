import Foundation

final class NavigationPersistence {
    private let defaults: UserDefaults
    let authorization: HistoryAuthorization
    private var generation: Int
    init(defaults: UserDefaults, authorization: HistoryAuthorization) {
        self.defaults = defaults; self.authorization = authorization; generation = authorization.generation
    }
    func resetGeneration() { generation = authorization.generation }
    var requiresReset: Bool { generation != authorization.generation }
    func read() -> Data? { authorization.permitsNavigation(generation: generation) ? defaults.data(forKey: "navigation.v1") : nil }
    func save(_ bytes: Data) {
        guard authorization.permitsNavigation(generation: generation) else { return }
        defaults.set(bytes, forKey: "navigation.v1")
    }
}

// Volatile metadata stays in the presentation layer. This store contains only
// metadata authorized at the originating request and at the actual commit.
final class PlaybackTagPersistence {
    private let url: URL
    private let authorization: HistoryAuthorization
    private(set) var values: [ResourceID: MusicTags]
    init(root: URL, authorization: HistoryAuthorization) {
        self.url = root.appendingPathComponent("tags.json"); self.authorization = authorization
        values = (try? BackupArchive.read(url)).flatMap { try? JSONDecoder().decode([ResourceID: MusicTags].self, from: $0) } ?? [:]
    }
    func record(_ tags: MusicTags, item: MediaItem, generation: Int) throws {
        guard authorization.permits(item, generation: generation) else { return }
        var next = values; next[item.id] = tags
        try LibraryJournal.write(next, to: url); values = next
    }
}
