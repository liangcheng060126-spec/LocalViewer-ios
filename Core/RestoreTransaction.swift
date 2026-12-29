import Foundation

struct RestoreSnapshot: Codable {
    var files: [String: Data]
    var absent: [String]
    var preferences: [String: BackupPreference]
    var credentials: [BackupCredential]
    var transactionID: UUID?
}
enum RestoreTransaction {
    static let filenames = ["library.json", "progress.json", "media-index-v1.json", "network-sources-v1.json",
        "network-library-links-v1.json", "network-playback-v1.json", "music-playlists-v1.json", "music-queue-v1.json", ReaderModeProgressStore.filename]
    static let journalName = "restore-rollback-v1.bin"
    static let aad = Data("LocalViewer.restore.rollback.v1".utf8)
    static func snapshot(root: URL, preferences: [String: BackupPreference], credentials: [BackupCredential]) throws -> RestoreSnapshot {
        var files: [String: Data] = [:], absent: [String] = []
        var total = 0
        for name in filenames {
            let url = root.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                let bytes = try BackupArchive.read(url); total += bytes.count
                guard total <= BackupArchive.maximumBytes / 2 else { throw BackupFailure.tooLarge }; files[name] = bytes
            } else { absent.append(name) }
        }
        return RestoreSnapshot(files: files, absent: absent, preferences: preferences, credentials: credentials)
    }
    static func recover(root: URL, key: Data, transactionID: UUID? = nil, restorePrivate: (RestoreSnapshot) throws -> Void) throws {
        let url = root.appendingPathComponent(journalName)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let bytes = try BackupArchive.read(url)
        let snapshot = try JSONDecoder().decode(RestoreSnapshot.self, from: BackupCrypto.open(bytes, key: key, aad: aad))
        guard transactionID == nil || snapshot.transactionID == transactionID else { throw BackupFailure.rollback }
        guard Set(snapshot.files.keys).isDisjoint(with: snapshot.absent),
              Set(snapshot.files.keys).union(snapshot.absent) == Set(filenames) else { throw BackupFailure.rollback }
        // Keep the journal until every participant has restored successfully.
        for name in filenames {
            let target = root.appendingPathComponent(name)
            if let bytes = snapshot.files[name] { try bytes.write(to: target, options: .atomic) }
            else if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        }
        try restorePrivate(snapshot)
        try FileManager.default.removeItem(at: url)
    }
    static func commit(root: URL, files: [String: Data], snapshot: RestoreSnapshot, key: Data,
                       applyPrivate: () throws -> Void, restorePrivate: (RestoreSnapshot) throws -> Void,
                       retainJournal: Bool = false, checkpoint: (Int) throws -> Void = { _ in }) throws {
        guard Set(files.keys) == Set(filenames) else { throw BackupFailure.invalid }
        let journal = root.appendingPathComponent(journalName)
        guard !FileManager.default.fileExists(atPath: journal.path) else { throw BackupFailure.rollback }
        try preflight(files: files, snapshot: snapshot)
        let rollback = try JSONEncoder().encode(snapshot)
        guard rollback.count < BackupArchive.maximumBytes - 128 else { throw BackupFailure.tooLarge }
        try BackupCrypto.seal(rollback, key: key, aad: aad).write(to: journal, options: .atomic)
        do {
            for (index, name) in filenames.enumerated() {
                try files[name]!.write(to: root.appendingPathComponent(name), options: .atomic)
                try checkpoint(index)
            }
            try applyPrivate(); try checkpoint(filenames.count)
            if !retainJournal { try FileManager.default.removeItem(at: journal) }
        } catch {
            do { try recover(root: root, key: key, restorePrivate: restorePrivate) }
            catch { throw BackupFailure.rollback }
            throw BackupFailure.invalid
        }
    }
    static func preflight(files: [String: Data], snapshot: RestoreSnapshot, unfinishedTransfers: Bool = false, root: URL? = nil) throws {
        // Pure checks: callers run this before sessions, files or keys are changed.
        guard !unfinishedTransfers else { throw BackupFailure.conflict }
        guard Set(files.keys) == Set(filenames) else { throw BackupFailure.invalid }
        let encoded = try JSONEncoder().encode(snapshot).count
        guard files.values.allSatisfy({ $0.count <= BackupArchive.maximumBytes }),
              snapshot.files.values.reduce(0, { $0 + $1.count }) <= BackupArchive.maximumBytes / 2,
              encoded < BackupArchive.maximumBytes - 128 else { throw BackupFailure.tooLarge }
        if let root = root {
            let attributes = try FileManager.default.attributesOfFileSystem(forPath: root.path)
            let targetBytes = files.values.reduce(0) { $0 + $1.count }
            let requiredBytes = UInt64(encoded * 2 + targetBytes * 2 + 1024 * 1024)
            guard let free = attributes[.systemFreeSize] as? NSNumber,
                  free.uint64Value >= requiredBytes else { throw BackupFailure.tooLarge }
        }
    }
    static func files(_ value: BackupPayload) throws -> [String: Data] {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let files = try ["library.json": encoder.encode(value.books),
            "progress.json": encoder.encode(Dictionary(uniqueKeysWithValues: value.books.map { ($0.id.uuidString, $0.progress) })),
            "media-index-v1.json": encoder.encode(value.catalog), "network-sources-v1.json": encoder.encode(value.networkSources),
            "network-library-links-v1.json": encoder.encode(value.networkLinks), "network-playback-v1.json": encoder.encode(value.remotePlayback),
            "music-playlists-v1.json": encoder.encode(value.playlists), "music-queue-v1.json": encoder.encode(value.queue),
            ReaderModeProgressStore.filename: encoder.encode(value.readerModeProgress)]
        for (name, data) in files {
            guard data.count <= BackupArchive.maximumBytes else { throw BackupFailure.tooLarge }
            switch name {
            case "network-sources-v1.json": _ = try PersistentState.decode([NetworkSource].self, data: data, name: name)
            case "network-library-links-v1.json": _ = try PersistentState.decode([MediaItem].self, data: data, name: name)
            case "network-playback-v1.json": _ = try PersistentState.decode([RemotePlaybackDescriptor].self, data: data, name: name)
            case "music-playlists-v1.json": _ = try PersistentState.decode([SavedMusicPlaylist].self, data: data, name: name)
            case "music-queue-v1.json": _ = try PersistentState.decode(MusicQueue.self, data: data, name: name)
            default: break
            }
        }
        return files
    }
}
