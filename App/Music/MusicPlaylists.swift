import Foundation
import Combine

@MainActor final class MusicPlaylistStore: ObservableObject {
    @Published private(set) var values: [SavedMusicPlaylist] = []
    @Published var failure = false
    private let url: URL?
    init() {
        url = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("music-playlists-v1.json")
        if let url = url, let data = try? Data(contentsOf: url), data.count <= 32 * 1024 * 1024 { values = (try? JSONDecoder().decode([SavedMusicPlaylist].self, from: data)) ?? [] }
    }
    func save(name: String, entries: [PlaybackEntry]) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200, !entries.isEmpty, entries.count <= 20_000, values.count < 256 else { failure = true; return }
        var next = values; next.append(SavedMusicPlaylist(name: name, entries: entries)); commit(next)
    }
    func remove(_ id: UUID) { commit(values.filter { $0.id != id }) }
    func reload() throws {
        guard let url = url else { throw BackupFailure.invalid }
        values = FileManager.default.fileExists(atPath: url.path) ? try JSONDecoder().decode([SavedMusicPlaylist].self, from: BackupArchive.read(url)) : []
    }
    private func commit(_ next: [SavedMusicPlaylist]) {
        guard let url = url else { failure = true; return }
        do { try LibraryJournal.write(next, to: url); values = next } catch { failure = true }
    }
}
