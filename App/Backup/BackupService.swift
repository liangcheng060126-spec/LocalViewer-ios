import Foundation

@MainActor enum BackupService {
    static func capture(_ model: AppModel, credentials: Bool) async throws -> BackupPayload {
        guard let store = model.store, let index = model.index else { throw BackupFailure.invalid }
        let root = store.root
        var payload = BackupPayload()
        payload.books = await store.snapshot(); payload.catalog = await index.snapshot()
        payload.preferences = try BackupPreferences.capture(.standard)
        payload.readerModeProgress = try model.preferences.snapshotModeProgress()
        payload.networkSources = model.network.sources
        payload.networkLinks = model.network.items
        func read<T: Decodable>(_ name: String, fallback: T) throws -> T {
            let url = root.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path) ? try JSONDecoder().decode(T.self, from: BackupArchive.read(url)) : fallback
        }
        payload.remotePlayback = try read("network-playback-v1.json", fallback: [RemotePlaybackDescriptor]())
        payload.playlists = try read("music-playlists-v1.json", fallback: [SavedMusicPlaylist]())
        payload.queue = try read("music-queue-v1.json", fallback: MusicQueue())
        if credentials {
            payload.credentials = try payload.networkSources.map { source in
                let credential = try model.network.credentials.load(source.id)
                return BackupCredential(sourceID: source.id, username: credential.username, password: credential.password, token: credential.token)
            }
        }
        return payload
    }
    static func export(_ model: AppModel, selection: BackupSelection, password: String?) async throws -> Data {
        guard !model.busy, let store = model.store, let index = model.index else { throw BackupFailure.conflict }
        if selection.credentials { guard selection.sources, password != nil else { throw BackupFailure.password } }
        if let password = password { try BackupCrypto.checkPassword(password) }
        model.setMaintenance(true)
        await store.freeze(true); await index.freeze(true)
        do {
            let payload = try await capture(model, credentials: selection.credentials).selected(selection)
            let data = try await Task.detached(priority: .userInitiated) { try BackupArchive.encode(payload, password: password) }.value
            await store.freeze(false); await index.freeze(false); model.setMaintenance(false)
            return data
        } catch {
            await store.freeze(false); await index.freeze(false); model.setMaintenance(false); throw error
        }
    }
}
