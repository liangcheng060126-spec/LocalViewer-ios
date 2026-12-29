import Foundation

// The same bounded, validated reader is used for restore reload and cold launch.
enum PersistentState {
    static func write<T: Codable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(value)
        _ = try decode(T.self, data: bytes, name: url.lastPathComponent)
        try bytes.write(to: url, options: .atomic)
    }
    static func read<T: Decodable>(_ type: T.Type, root: URL, name: String, fallback: T) throws -> T {
        let url = root.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return fallback }
        return try decode(type, data: BackupArchive.read(url), name: name)
    }
    static func decode<T: Decodable>(_ type: T.Type, data: Data, name: String) throws -> T {
        guard data.count <= BackupArchive.maximumBytes else { throw BackupFailure.tooLarge }
        let value = try JSONDecoder().decode(type, from: data)
        switch name {
        case "network-sources-v1.json":
            guard let sources = value as? [NetworkSource], sources.count <= 1024,
                  Set(sources.map(\.id)).count == sources.count else { throw BackupFailure.invalid }
            for source in sources { _ = try source.validated() }
        case "network-library-links-v1.json":
            guard let items = value as? [MediaItem], items.count <= 200_000,
                  Set(items.map(\.id)).count == items.count else { throw BackupFailure.invalid }
            for item in items { try BackupValidation.item(item) }
        case "network-playback-v1.json":
            guard let records = value as? [RemotePlaybackDescriptor], records.count <= 20_000,
                  Set(records.map { ResourceID(sourceID: $0.sourceID, objectID: $0.id) }).count == records.count else { throw BackupFailure.invalid }
            for record in records { _ = try RemotePlaybackDescriptor(record.entry, sourceID: record.sourceID) }
        case "music-queue-v1.json":
            guard let queue = value as? MusicQueue else { throw BackupFailure.invalid }
            _ = try queue.validated(); try BackupValidation.entries(queue.entries)
        case "music-playlists-v1.json":
            guard let playlists = value as? [SavedMusicPlaylist], playlists.count <= 256,
                  Set(playlists.map(\.id)).count == playlists.count else { throw BackupFailure.invalid }
            for list in playlists {
                guard !list.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, list.name.count <= 200 else { throw BackupFailure.invalid }
                try BackupValidation.entries(list.entries)
            }
        default: break
        }
        return value
    }
    static func playback(root: URL, sources: [NetworkSource]) throws -> [RemotePlaybackDescriptor] {
        let records = try read([RemotePlaybackDescriptor].self, root: root, name: "network-playback-v1.json", fallback: [])
        let ids = Set(sources.map(\.id))
        return records.filter { ids.contains($0.sourceID) }
    }
}

@MainActor final class RestoreLease {
    static let shared = RestoreLease()
    private(set) var owner: UUID?
    func acquire() throws -> UUID {
        guard owner == nil else { throw BackupFailure.conflict }
        let id = UUID(); owner = id; return id
    }
    func release(_ id: UUID) { if owner == id { owner = nil } }
}

struct RestoreKeyRecord: Codable {
    let transactionID: UUID
    let key: Data
    static func decode(_ text: String) throws -> RestoreKeyRecord {
        if let data = Data(base64Encoded: text), data.count == 32 {
            // Recover journals made by build 5 without replacing their key.
            return RestoreKeyRecord(transactionID: legacyID, key: data)
        }
        let record = try JSONDecoder().decode(Self.self, from: Data(text.utf8))
        guard record.key.count == 32 else { throw BackupFailure.rollback }
        return record
    }
    static let legacyID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
    func encoded() throws -> String { String(decoding: try JSONEncoder().encode(self), as: UTF8.self) }
    static func clearIfFinished(root: URL, clear: () throws -> Void) throws {
        guard !FileManager.default.fileExists(atPath: root.appendingPathComponent(RestoreTransaction.journalName).path) else { return }
        try clear()
    }
}
