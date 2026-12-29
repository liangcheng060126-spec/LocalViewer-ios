import Foundation
import UIKit
import ImageIO

// No UIKit state crosses the network boundary. This serial decoder owns only
// ready, immutable bytes; it never waits synchronously for an asynchronous read.
actor GalleryDecoder {
    static let shared = GalleryDecoder()
    private let cache = NSCache<NSString, UIImage>()
    init() { cache.totalCostLimit = 96 * 1024 * 1024 }
    func validate(_ data: Data) throws {
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 16, kCGImageSourceShouldCacheImmediately: true] as CFDictionary), image.width > 0, image.height > 0 else { throw DocumentError.corrupt }
    }
    func render(_ data: Data, key: String, target: CGSize) throws -> (UIImage, CGFloat) {
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              let aspect = GalleryRules.aspect(width: width, height: height, orientation: (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1),
              width <= 1_000_000, height <= 1_000_000 else { throw DocumentError.corrupt }
        let ratio = max(width, height) / min(width, height)
        let maxPixels = min(8192, Int(sqrt(24_000_000 * min(1000, ratio))))
        let pixels = min(maxPixels, max(1, Int(ceil(max(target.width, target.height)))))
        let cacheKey = (key + ":" + String(pixels)) as NSString
        if let image = cache.object(forKey: cacheKey) { return (image, CGFloat(aspect)) }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              cg.height > 0, cg.width <= 24_000_000 / cg.height else { throw DocumentError.tooLarge }
        let image = UIImage(cgImage: cg)
        try Task.checkCancellation()
        // Decoded images are isolated by a session key. Explicit cache clearing
        // and privacy changes revoke old session entries.
        cache.setObject(image, forKey: cacheKey, cost: cg.bytesPerRow * cg.height)
        return (image, CGFloat(aspect))
    }
    func metadata(_ data: Data, name: String) -> [String: String] {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return [:] }
        return ReaderMetadata.image(source, name: name)
    }
    func clear() { cache.removeAllObjects() }
}

@MainActor final class RemoteImagePageSource {
    let provider: any RemoteProvider
    let entries: [String: RemoteEntry]
    let revision: Int
    let epoch: UUID
    let container: String
    let cachePermit: GalleryHistoryPermit?
    var historyPermitted: () -> Bool = { true }
    let session = UUID()
    private var requests: [UUID: Task<Void, Never>] = [:]
    private var closed = false
    init(entries: [String: RemoteEntry], provider: any RemoteProvider, revision: Int, epoch: UUID, container: String, cache: GalleryHistoryPermit?) {
        self.entries = entries; self.provider = provider; self.revision = revision; self.epoch = epoch; self.container = container; cachePermit = cache
    }
    @discardableResult func render(id: String, target: CGSize, priority: GalleryPriority, completion: @escaping (Result<UIImage, Error>, CGFloat) -> Void) -> ReaderRequest {
        let token = UUID()
        let task = Task { [weak self] in
            guard let self = self, !self.closed, let entry = self.entries[id] else { return }
            defer { self.requests.removeValue(forKey: token) }
            do {
                let policy = PrivacyAuthorization.shared.generation
                let limit = priority == .thumbnail ? GalleryBudget.thumbnailBytes : GalleryBudget.pageBytes
                let data = try await RemoteGalleryLoader.shared.bytes(entry: entry, provider: self.provider, container: self.container, epoch: self.epoch, session: self.session, priority: priority, limit: limit, cacheAllowed: self.cachePermit?.permits == true, permit: self.cachePermit)
                try Task.checkCancellation()
                let decoded: (UIImage, CGFloat)
                do { decoded = try await GalleryDecoder.shared.render(data, key: self.session.uuidString + id, target: target) }
                catch {
                    let source = await self.provider.source
                    source.recordDiagnostic(.read, failure: DiagnosticError.classify(error), phase: .decode)
                    await RemoteGalleryLoader.shared.discard(entry: entry, source: source)
                    throw error
                }
                try Task.checkCancellation()
                guard !self.closed, policy == PrivacyAuthorization.shared.generation,
                      await RemoteGalleryLoader.shared.epoch((await self.provider.source).id) == self.epoch else { return }
                completion(.success(decoded.0), decoded.1)
            } catch {
                guard !Task.isCancelled, !self.closed else { return }
                let source = await self.provider.source
                if await RemoteGalleryLoader.shared.epoch(source.id) != self.epoch { completion(.failure(NetworkFailure.changed), 0.7); return }
                guard HTTPTransport.failure(error) != .cancelled else { return }
                completion(.failure(error), 0.7)
            }
        }
        requests[token] = task
        return ReaderRequest(cancel: { task.cancel() })
    }
    func prefetch(id: String, completion: @escaping () -> Void) -> ReaderRequest {
        let token = UUID()
        let task = Task { [weak self] in
            guard let self = self, !self.closed, let entry = self.entries[id] else { return }
            defer { self.requests.removeValue(forKey: token) }
            _ = try? await RemoteGalleryLoader.shared.bytes(entry: entry, provider: self.provider, container: self.container, epoch: self.epoch, session: self.session, priority: .prefetch, cacheAllowed: self.cachePermit?.permits == true, permit: self.cachePermit)
            if !Task.isCancelled, !self.closed { completion() }
        }
        requests[token] = task
        return ReaderRequest(cancel: { task.cancel() })
    }
    func metadata(id: String, completion: @escaping ([String: String]) -> Void) -> ReaderRequest {
        let token = UUID()
        let task = Task { [weak self] in
            guard let self = self, !self.closed, let entry = self.entries[id] else { return }
            defer { self.requests.removeValue(forKey: token) }
            do {
                let data = try await RemoteGalleryLoader.shared.bytes(entry: entry, provider: self.provider, container: self.container, epoch: self.epoch, session: self.session, priority: .action, cacheAllowed: self.cachePermit?.permits == true, permit: self.cachePermit)
                let metadata = await GalleryDecoder.shared.metadata(data, name: entry.imageFilename)
                try Task.checkCancellation(); guard !self.closed else { return }; completion(metadata)
            } catch { if !Task.isCancelled { completion([:]) } }
        }
        requests[token] = task; return ReaderRequest(cancel: { task.cancel() })
    }
    func cancelRequests() { requests.values.forEach { $0.cancel() }; requests = [:] }
    func close() { closed = true; cancelRequests(); Task { await RemoteGalleryLoader.shared.closeSession(session); await GalleryDecoder.shared.clear() } }
}
