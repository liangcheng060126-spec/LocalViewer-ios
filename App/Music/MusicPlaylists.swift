import Foundation
import Combine

@MainActor final class MusicPlaylistStore: ObservableObject {
    @Published private(set) var values: [SavedMusicPlaylist] = []
    @Published var failure = false
    private let url: URL?
    private var loaded = false
    init() {
        url = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("music-playlists-v1.json")
        do { try reload() } catch { failure = true }
    }
    func save(name: String, entries: [PlaybackEntry]) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200, !entries.isEmpty, entries.count <= 20_000, values.count < 256 else { failure = true; return }
        var next = values; next.append(SavedMusicPlaylist(name: name, entries: entries)); commit(next)
    }
    func remove(_ id: UUID) { commit(values.filter { $0.id != id }) }
    func reload() throws {
        guard let url = url else { throw BackupFailure.invalid }
        values = try PersistentState.read([SavedMusicPlaylist].self, root: url.deletingLastPathComponent(), name: url.lastPathComponent, fallback: [])
        loaded = true
    }
    private func commit(_ next: [SavedMusicPlaylist]) {
        guard loaded, let url = url else { failure = true; return }
        do { try PersistentState.write(next, to: url); values = next } catch { failure = true }
    }
}
