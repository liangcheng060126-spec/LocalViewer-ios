import Foundation
import UIKit
import ImageIO

actor RemoteThumbnailLoader {
    static let shared = RemoteThumbnailLoader()
    private let memory = NSCache<NSString, UIImage>()
    private let requests = GalleryRequests<Data>()
    private var generation = UUID()
    private let session = UUID()
    private let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("RemoteThumbnails", isDirectory: true)
    private struct File { let url: URL; let bytes: Int; var touched: Date }
    private var files: [String: File] = [:]
    private var prepared = false
    init() { memory.totalCostLimit = GalleryBudget.thumbnailMemoryBytes }
    private func check(_ policy: Int) throws {
        try Task.checkCancellation()
        guard PrivacyAuthorization.shared.policy.serverArtwork, PrivacyAuthorization.shared.generation == policy else { throw NetworkFailure.cancelled }
    }
    private func decode(_ data: Data) throws -> UIImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: GalleryBudget.thumbnailPixels, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { throw DocumentError.corrupt }
        return UIImage(cgImage: cg)
    }
    func image(entry: RemoteEntry, provider: any RemoteProvider, epoch: UUID) async throws -> UIImage {
        let source = await provider.source, policy = PrivacyAuthorization.shared.generation, generation = generation
        try check(policy)
        guard await RemoteGalleryLoader.shared.epoch(source.id) == epoch else { throw NetworkFailure.changed }
        let key = RemoteGalleryLoader.digest([source.id.uuidString, String(source.revision), source.accountReference.uuidString, epoch.uuidString, entry.id, entry.cover?.absoluteString ?? "", entry.validator ?? session.uuidString, String(entry.size), String(GalleryBudget.thumbnailPixels), String(policy)])
        let cache = PrivacyAuthorization.shared.policy.coverCache
        if cache, let image = memory.object(forKey: key as NSString) { return image }
        let data = try await requests.value(key: key, source: source.id, limit: 1, priority: .thumbnail) {
            try await self.load(key: key, entry: entry, provider: provider, epoch: epoch, policy: policy, generation: generation, cache: cache)
        }
        try check(policy)
        guard generation == self.generation, await RemoteGalleryLoader.shared.epoch(source.id) == epoch else { throw NetworkFailure.changed }
        let image = try decode(data)
        if cache, let cg = image.cgImage { memory.setObject(image, forKey: key as NSString, cost: cg.bytesPerRow * cg.height) }
        return image
    }
    private func load(key: String, entry: RemoteEntry, provider: any RemoteProvider, epoch: UUID, policy: Int, generation: UUID, cache: Bool) async throws -> Data {
        try check(policy)
        if cache, let file = files[key], let data = try? Data(contentsOf: file.url), (try? decode(data)) != nil {
            files[key]?.touched = Date(); return data
        }
        let raw = try await RemoteGalleryLoader.shared.bytes(entry: entry, provider: provider, container: "thumbnail", epoch: epoch, session: session, priority: .thumbnail, limit: GalleryBudget.thumbnailBytes, cacheAllowed: false, artwork: true)
        let image: UIImage
        do { image = try decode(raw) }
        catch { let source = await provider.source; source.recordDiagnostic(.read, failure: DiagnosticError.classify(error), phase: .decode); throw error }
        guard let data = image.jpegData(compressionQuality: 0.82) else { throw DocumentError.corrupt }
        try check(policy)
        guard generation == self.generation else { throw NetworkFailure.cancelled }
        if cache, PrivacyAuthorization.shared.policy.coverCache {
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                if !prepared {
                    for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) { try? FileManager.default.removeItem(at: url) }
                    prepared = true
                }
                var total = files.values.reduce(0) { $0 + $1.bytes }
                for (old, file) in files.sorted(by: { $0.value.touched < $1.value.touched }) {
                    guard files.count >= GalleryBudget.thumbnailCount || total + data.count > GalleryBudget.thumbnailDiskBytes else { break }
                    total -= file.bytes; try? FileManager.default.removeItem(at: file.url); files.removeValue(forKey: old)
                }
                let target = root.appendingPathComponent(key + ".jpg")
                try data.write(to: target, options: .atomic); files[key] = File(url: target, bytes: data.count, touched: Date())
            } catch { let source = await provider.source; source.recordDiagnostic(.read, failure: DiagnosticError.classify(error), phase: .storage) }
        }
        return data
    }
    func clear() async {
        generation = UUID(); await requests.invalidate(); memory.removeAllObjects()
        for file in files.values { try? FileManager.default.removeItem(at: file.url) }
        files = [:]
        for url in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: url) }
    }
}
