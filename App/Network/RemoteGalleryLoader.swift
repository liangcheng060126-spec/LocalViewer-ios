import Foundation
import CryptoKit

actor RemoteGalleryLoader {
    static let shared = RemoteGalleryLoader()
    private let requests = GalleryRequests<Data>()
    private var epochs: [UUID: UUID] = [:]
    private var cacheGeneration = UUID()
    private struct Cached {
        let url: URL
        let bytes: Int
        var touched: Date
    }
    private var files: [String: Cached] = [:]
    private var budget = GalleryCacheRules(byteLimit: GalleryBudget.originalDiskBytes, countLimit: GalleryBudget.originalCount)
    private struct Buffer { let data: Data; let session: UUID; var touched: Date }
    private var buffers: [String: Buffer] = [:]
    private var originals: [String: String] = [:]
    private let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("RemoteGallery", isDirectory: true)
    private var prepared = false
    private func prepare() throws {
        guard !prepared else { return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Metadata is session-only; an unverified file is never reused after launch.
        for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) { try? FileManager.default.removeItem(at: url) }
        prepared = true
    }
    static func digest(_ components: [String]) -> String {
        let encoded = components.map { "\($0.utf8.count):" + $0 }.joined()
        return SHA256.hash(data: Data(encoded.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    func epoch(_ source: UUID) -> UUID {
        if let epoch = epochs[source] { return epoch }
        let epoch = UUID(); epochs[source] = epoch; return epoch
    }
    func bytes(entry: RemoteEntry, provider: any RemoteProvider, container: String, epoch: UUID, session: UUID, priority: GalleryPriority, limit: Int = GalleryBudget.pageBytes, cacheAllowed: Bool, permit: GalleryHistoryPermit? = nil, artwork: Bool = false) async throws -> Data {
        let source = await provider.source
        guard self.epoch(source.id) == epoch else { throw NetworkFailure.changed }
        try checkPolicy(artwork: artwork)
        let policy = PrivacyAuthorization.shared.generation
        let reusable = cacheAllowed && (permit?.permits ?? true) && PrivacyAuthorization.shared.policy.coverCache
        let identity = Self.digest([source.id.uuidString, String(source.revision), source.accountReference.uuidString, epoch.uuidString, entry.id, entry.path, entry.validator ?? session.uuidString, String(entry.size), String(policy)])
        if artwork, entry.cover == nil, let originalKey = originals[identity] {
            if let buffer = buffers[originalKey] { buffers[originalKey]?.touched = Date(); return buffer.data }
            if reusable || PrivacyAuthorization.shared.policy.coverCache, let cached = files[originalKey], let data = try? Data(contentsOf: cached.url), data.count == cached.bytes { budget.touch(originalKey); return data }
        }
        guard artwork && entry.cover != nil || entry.size <= Int64(limit) else { throw NetworkFailure.tooLarge }
        let key = Self.digest([identity, container, String(limit), reusable ? "cache" : session.uuidString, artwork ? "artwork" : "body"])
        if !artwork, let buffer = buffers[key] { buffers[key]?.touched = Date(); return buffer.data }
        let generation = cacheGeneration
        let result = try await requests.value(key: key, source: source.id, limit: source.kind == .smb ? 1 : source.concurrency, priority: priority) {
            try await self.fetch(key: key, entry: entry, provider: provider, source: source, epoch: epoch, generation: generation, policy: policy, limit: limit, cacheAllowed: cacheAllowed, permit: permit, artwork: artwork)
        }
        try checkPolicy(artwork: artwork)
        guard self.epoch(source.id) == epoch, generation == cacheGeneration, policy == PrivacyAuthorization.shared.generation else { throw NetworkFailure.changed }
        if !artwork {
            var total = buffers.values.reduce(0) { $0 + $1.data.count }
            for (old, buffer) in buffers.sorted(by: { $0.value.touched < $1.value.touched }) where old != key {
                guard total + result.count > 2 * GalleryBudget.pageBytes else { break }
                total -= buffer.data.count; buffers.removeValue(forKey: old)
            }
            buffers[key] = Buffer(data: result, session: session, touched: Date()); originals[identity] = key
        }
        return result
    }
    private func checkPolicy(artwork: Bool) throws {
        try Task.checkCancellation()
        if artwork && !PrivacyAuthorization.shared.policy.serverArtwork { throw NetworkFailure.cancelled }
    }
    private func fetch(key: String, entry: RemoteEntry, provider: any RemoteProvider, source: NetworkSource, epoch: UUID, generation: UUID, policy: Int, limit: Int, cacheAllowed: Bool, permit: GalleryHistoryPermit?, artwork: Bool) async throws -> Data {
        try checkPolicy(artwork: artwork)
        guard self.epoch(source.id) == epoch, generation == cacheGeneration, policy == PrivacyAuthorization.shared.generation else { throw NetworkFailure.changed }
        let persist = cacheAllowed && (permit?.permits ?? true) && PrivacyAuthorization.shared.policy.coverCache && limit == GalleryBudget.pageBytes
        if persist, let cached = files[key] {
            if let data = try? Data(contentsOf: cached.url), data.count == cached.bytes, !data.isEmpty {
                files[key]?.touched = Date(); budget.touch(key); return data
            }
            remove(key)
        }
        let reservation = UUID(), reserved = entry.size > 0 ? Int(entry.size) : limit
        defer { budget.release(reservation) }
        if persist { for old in try budget.reserve(reserved, id: reservation) { remove(old) } }
        let data: Data
        do {
            data = artwork ? try await provider.artworkBytes(entry, limit: limit) : try await provider.imageBytes(entry, limit: limit)
            try GalleryBudget.validate(count: data.count, expected: !artwork && entry.size > 0 ? entry.size : nil, limit: limit)
            try checkPolicy(artwork: artwork)
            guard self.epoch(source.id) == epoch, generation == cacheGeneration, policy == PrivacyAuthorization.shared.generation else { throw NetworkFailure.changed }
        } catch {
            source.recordDiagnostic(.read, failure: DiagnosticError.classify(error), phase: .response)
            throw error
        }
        if !artwork {
            do { try await GalleryDecoder.shared.validate(data) }
            catch { source.recordDiagnostic(.read, failure: DiagnosticError.classify(error), phase: .decode); throw error }
            try checkPolicy(artwork: artwork)
            guard self.epoch(source.id) == epoch, generation == cacheGeneration, policy == PrivacyAuthorization.shared.generation else { throw NetworkFailure.changed }
        }
        if persist, permit?.permits ?? true, PrivacyAuthorization.shared.policy.coverCache {
            do {
                try prepare()
                for old in try budget.publish(key: key, bytes: data.count, reservation: reservation) { remove(old) }
                let target = root.appendingPathComponent(key)
                try data.write(to: target, options: .atomic)
                files[key] = Cached(url: target, bytes: data.count, touched: Date())
            } catch {
                budget.remove(key)
                source.recordDiagnostic(.read, failure: DiagnosticError.classify(error), phase: .storage)
            }
        }
        return data
    }
    private func remove(_ key: String) {
        budget.remove(key)
        if let file = files.removeValue(forKey: key) { try? FileManager.default.removeItem(at: file.url) }
    }
    func discard(entry: RemoteEntry, source: NetworkSource) { clearFiles() }
    private func clearFiles() { for key in Array(files.keys) { remove(key) }; buffers = [:]; originals = [:] }
    func revokeDurableCache() { for key in Array(files.keys) { remove(key) }; originals = originals.filter { buffers[$0.value] != nil } }
    func releaseBuffers() { buffers = [:] }
    func closeSession(_ session: UUID) { buffers = buffers.filter { $0.value.session != session }; originals = originals.filter { files[$0.value] != nil || buffers[$0.value] != nil } }
    func clear() async {
        cacheGeneration = UUID(); await requests.invalidate(); clearFiles()
        // Include unindexed files left by a previous process, even before the
        // first request has prepared this actor's session metadata.
        for url in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: url) }
    }
    func invalidate(_ id: UUID) async {
        epochs[id] = UUID(); cacheGeneration = UUID()
        await requests.invalidate(source: id); clearFiles()
    }
}
