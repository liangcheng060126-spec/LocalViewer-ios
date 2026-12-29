import Foundation
import Combine
import UIKit

@MainActor final class NetworkWorkspace: ObservableObject {
    @Published private(set) var sources: [NetworkSource] = []
    @Published private(set) var items: [MediaItem] = []
    @Published var failure: NetworkFailure?
    let credentials = CredentialStore()
    private var providers: [UUID: any RemoteProvider] = [:]
    private var maintenance = false
    private let root: URL?
    private var playbackRecords: [RemotePlaybackDescriptor] = []
    private var transientPlaybackRecords: [RemotePlaybackDescriptor] = []
    var playbackItems: [MediaItem] {
        let values = RestorePlan.merged(playbackRecords, transientPlaybackRecords, id: { ResourceID(sourceID: $0.sourceID, objectID: $0.id) })
        return values.compactMap { record in sources.first { $0.id == record.sourceID }.map { record.item(source: $0) } }
    }
    let cache: RemoteCache
    weak var model: AppModel?
    lazy var transfers = TransferCenter(workspace: self)
    init() {
        let location = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        root = location; cache = RemoteCache(root: location ?? FileManager.default.temporaryDirectory)
        do {
            guard let root = root else { throw NetworkFailure.permission }
            let url = root.appendingPathComponent("network-sources-v1.json")
            if FileManager.default.fileExists(atPath: url.path) {
                let data = try Data(contentsOf: url); guard data.count <= 4 * 1024 * 1024 else { throw NetworkFailure.tooLarge }
                sources = try JSONDecoder().decode([NetworkSource].self, from: data).map { try $0.validated() }
                guard sources.count <= 1024, Set(sources.map(\.id)).count == sources.count else { throw NetworkFailure.malformed }
            }
            let links = root.appendingPathComponent("network-library-links-v1.json")
            if FileManager.default.fileExists(atPath: links.path) {
                let data = try Data(contentsOf: links); guard data.count <= 16 * 1024 * 1024 else { throw NetworkFailure.tooLarge }
                items = try JSONDecoder().decode([MediaItem].self, from: data).filter { item in sources.contains { $0.id == item.id.sourceID } }
                guard Set(items.map(\.id)).count == items.count else { throw NetworkFailure.malformed }
            }
            let playback = root.appendingPathComponent("network-playback-v1.json")
            if FileManager.default.fileExists(atPath: playback.path) {
                do {
                    let data = try Data(contentsOf: playback); guard data.count <= 16 * 1024 * 1024 else { throw NetworkFailure.tooLarge }
                    let decoded = try JSONDecoder().decode([RemotePlaybackDescriptor].self, from: data)
                    guard decoded.count <= 20_000 else { throw NetworkFailure.tooLarge }
                    var seen = Set<ResourceID>()
                    playbackRecords = try decoded.filter { record in sources.contains { $0.id == record.sourceID } }.map { record in
                        let validated = try RemotePlaybackDescriptor(record.entry, sourceID: record.sourceID)
                        guard seen.insert(ResourceID(sourceID: record.sourceID, objectID: record.id)).inserted else { throw NetworkFailure.malformed }
                        return validated
                    }
                } catch { playbackRecords = []; failure = .malformed }
            }
        } catch { sources = []; items = []; failure = .malformed }
        // No network activity, permission request or Keychain access occurs during app launch diagnostics.
    }
    func provider(_ id: UUID) throws -> any RemoteProvider {
        guard !maintenance else { throw NetworkFailure.cancelled }
        if let provider = providers[id] { return provider }
        guard let source = sources.first(where: { $0.id == id }) else { throw NetworkFailure.notFound }
        let credential = try credentials.load(source.id)
        let provider: any RemoteProvider = source.kind == .smb ? SMBProvider(source: source, credentials: credential) : HTTPRemoteProvider(source: source, credentials: credential)
        providers[id] = provider; return provider
    }
    func save(_ proposed: NetworkSource, credential: SourceCredentials) async throws {
        guard !maintenance else { throw NetworkFailure.cancelled }
        guard let root = root else { throw NetworkFailure.permission }
        var source = try proposed.validated()
        let old = sources.first { $0.id == source.id }
        source.revision = (old?.revision ?? 0) + 1; source.accountReference = UUID(); source.alternate = nil
        let previousCredential = try credentials.load(source.id)
        try credentials.save(credential, id: source.id)
        var next = sources; next.removeAll { $0.id == source.id }; next.append(source)
        do { try LibraryJournal.write(next, to: root.appendingPathComponent("network-sources-v1.json")) }
        catch { try? credentials.save(previousCredential, id: source.id); throw error }
        sources = next
        await invalidate(source.id)
    }
    func remove(_ id: UUID) async throws {
        guard !maintenance else { throw NetworkFailure.cancelled }
        guard let root = root, let source = sources.first(where: { $0.id == id }) else { throw NetworkFailure.notFound }
        await invalidate(id)
        guard !maintenance else { throw NetworkFailure.cancelled }
        let next = sources.filter { $0.id != id }
        let previousCredential = try credentials.load(source.id)
        try credentials.remove(source.id)
        do { try LibraryJournal.write(next, to: root.appendingPathComponent("network-sources-v1.json")) }
        catch { try? credentials.save(previousCredential, id: source.id); throw NetworkFailure.permission }
        sources = next; items.removeAll { $0.id.sourceID == id }
        try LibraryJournal.write(items, to: root.appendingPathComponent("network-library-links-v1.json"))
        try await cache.removeSource(id); await model?.refresh()
    }
    private func invalidate(_ id: UUID) async {
        model?.playback.sourceChanged(id)
        await transfers.cancelSource(id)
        if let provider = providers.removeValue(forKey: id) { await provider.close() }
    }
    func playbackDescriptor(_ id: ResourceID) -> RemotePlaybackDescriptor? {
        transientPlaybackRecords.first { $0.sourceID == id.sourceID && $0.id == id.objectID } ?? playbackRecords.first { $0.sourceID == id.sourceID && $0.id == id.objectID }
    }
    func rememberPlayback(_ entries: [RemoteEntry], sourceID: UUID) throws {
        guard !maintenance else { throw NetworkFailure.cancelled }
        guard let root = root, let source = sources.first(where: { $0.id == sourceID }) else { throw NetworkFailure.notFound }
        var seen = Set<String>()
        let records = try entries.filter { seen.insert($0.id).inserted }.map { try RemotePlaybackDescriptor($0, sourceID: sourceID) }
        transientPlaybackRecords = Array(RestorePlan.merged(transientPlaybackRecords, records, id: { ResourceID(sourceID: $0.sourceID, objectID: $0.id) }).suffix(20_000))
        let permitted = records.filter { model?.historyAuthorization.permits($0.item(source: source)) == true }
        guard !permitted.isEmpty else { model?.objectWillChange.send(); return }
        let selected = Set(permitted.map(\.id))
        var next = playbackRecords.filter { $0.sourceID != sourceID || !selected.contains($0.id) }; next += permitted
        next = Array(next.suffix(20_000))
        try LibraryJournal.write(next, to: root.appendingPathComponent("network-playback-v1.json")); playbackRecords = next
        model?.objectWillChange.send()
    }
    func playbackArtwork(_ id: ResourceID) async -> UIImage? {
        guard model?.catalog.privacyPolicy.serverArtwork == true, model?.playback.preferences.bool("music_server_artwork") == true else { return nil }
        guard let descriptor = playbackDescriptor(id), let provider = try? provider(id.sourceID) as? HTTPRemoteProvider else { return nil }
        do {
            let source = provider.source
            let target: URL
            switch source.kind {
            case .plex:
                guard let path = descriptor.coverReference, path.hasPrefix("/library/") else { return nil }
                target = try NetworkPolicy.child(String(path.dropFirst()), base: source.baseURL)
            case .navidrome: target = try await provider.subsonicURL("getCoverArt", id: descriptor.coverReference ?? descriptor.id, extra: [URLQueryItem(name: "size", value: "512")])
            case .emby, .jellyfin: target = try NetworkPolicy.child("Items/" + descriptor.id + "/Images/Primary", base: source.baseURL)
            default: return nil
            }
            let transport = HTTPTransport(source: source, credentials: try credentials.load(source.id))
            let response = try await transport.send(transport.request(target), limit: 4 * 1024 * 1024)
            guard model?.catalog.privacyPolicy.serverArtwork == true, model?.playback.preferences.bool("music_server_artwork") == true else { return nil }
            return MusicArtwork.decode(response.data)
        } catch { return nil }
    }
    func recordIdentity(_ id: UUID, identity: String?) throws {
        guard !maintenance else { throw NetworkFailure.cancelled }
        guard let identity = identity, let position = sources.firstIndex(where: { $0.id == id }), let root = root else { return }
        if let previous = sources[position].serverID, previous != identity { throw NetworkFailure.identityMismatch }
        var next = sources; next[position].serverID = identity
        try LibraryJournal.write(next, to: root.appendingPathComponent("network-sources-v1.json")); sources = next
    }
    func approveAlternate(_ id: UUID, address: String) async throws {
        guard !maintenance else { throw NetworkFailure.cancelled }
        guard let source = sources.first(where: { $0.id == id }), let identity = source.serverID, !identity.isEmpty,
              [.plex, .emby, .jellyfin, .navidrome].contains(source.kind), let root = root else { throw NetworkFailure.identityMismatch }
        var candidate = source; candidate.address = address; candidate.alternate = nil; _ = try candidate.validated()
        let provider = HTTPRemoteProvider(source: candidate, credentials: try credentials.load(source.id))
        let observed = try await provider.test(); await provider.close()
        guard observed == identity else { throw NetworkFailure.identityMismatch }
        if source.kind == .emby || source.kind == .jellyfin {
            let transport = HTTPTransport(source: candidate, credentials: try credentials.load(source.id))
            let response = try await transport.send(transport.request(NetworkPolicy.child("Users/Me", base: candidate.baseURL)))
            guard try ServerCatalogParser.object(response.data)["Id"] as? String == source.userID else { throw NetworkFailure.identityMismatch }
        }
        guard !maintenance, let index = sources.firstIndex(where: { $0 == source }) else { throw NetworkFailure.changed }
        var next = sources
        next[index].alternate = AlternateApproval(sourceID: id, primary: source.address, address: address, accountReference: source.accountReference, serverID: identity, revision: source.revision)
        try LibraryJournal.write(next, to: root.appendingPathComponent("network-sources-v1.json")); sources = next
    }
    func alternateProvider(_ id: UUID) async throws -> any RemoteProvider {
        guard !maintenance else { throw NetworkFailure.cancelled }
        guard let source = sources.first(where: { $0.id == id }), let approval = source.alternate,
              approval.permits(source, observedID: source.serverID ?? "") else { throw NetworkFailure.approvalRequired }
        var candidate = source; candidate.address = approval.address
        let provider = HTTPRemoteProvider(source: candidate, credentials: try credentials.load(source.id))
        guard let observed = try await provider.test(), approval.permits(source, observedID: observed) else { await provider.close(); throw NetworkFailure.identityMismatch }
        await transfers.cancelSource(id)
        if let old = providers.removeValue(forKey: id) { await old.close() }
        providers[id] = provider
        return provider
    }
    func register(_ book: Book, entry: RemoteEntry, source: NetworkSource) throws {
        guard !maintenance else { throw NetworkFailure.cancelled }
        guard let root = root, sources.contains(where: { $0.id == source.id && $0.revision == source.revision }) else { throw NetworkFailure.changed }
        let stable = RemoteCache.key(entry.id)
        let item = MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: source.id, objectID: stable), relativePath: stable),
                             title: entry.title, kind: book.mediaKind ?? entry.kind, sourceKind: source.kind, size: book.byteCount ?? entry.size,
                             modified: entry.modified, capabilities: .localReadOnly, book: book)
        var next = items.filter { $0.id != item.id }; next.append(item)
        try LibraryJournal.write(next, to: root.appendingPathComponent("network-library-links-v1.json")); items = next
    }
    func quiesceForRestore() async {
        maintenance = true
        for source in sources { await transfers.cancelSource(source.id) }
        for provider in providers.values { await provider.close() }
        providers = [:]
    }
    func endMaintenance() { maintenance = false }
    func reloadAfterRestore() throws {
        transientPlaybackRecords = []
        guard let root = root else { throw BackupFailure.invalid }
        func read<T: Decodable>(_ name: String, fallback: T) throws -> T {
            let url = root.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path) ? try JSONDecoder().decode(T.self, from: BackupArchive.read(url)) : fallback
        }
        sources = try read("network-sources-v1.json", fallback: [NetworkSource]())
        items = try read("network-library-links-v1.json", fallback: [MediaItem]())
        playbackRecords = try read("network-playback-v1.json", fallback: [RemotePlaybackDescriptor]())
    }
}
