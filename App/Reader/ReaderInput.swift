import Foundation
import CryptoKit

enum ReaderInput {
    case document(URL, FilesLease?)
    case filesGallery(GalleryPlan, FilesLease)
    case remoteGallery(GalleryPlan, [String: RemoteEntry], any RemoteProvider, revision: Int, epoch: UUID, container: String, cache: GalleryHistoryPermit?)
    var plan: GalleryPlan? {
        switch self { case .document: return nil; case .filesGallery(let plan, _), .remoteGallery(let plan, _, _, _, _, _, _): return plan }
    }
    var documentURL: URL? { if case .document(let url, _) = self { return url }; return nil }
    static func bookID(_ id: ResourceID) -> UUID {
        let bytes = Array(SHA256.hash(data: Data((id.sourceID.uuidString + ":" + id.objectID).utf8)).prefix(16))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
    static func anchor(_ id: String) -> String { "img-v1-" + RemoteGalleryLoader.digest([id]) }
}

// Main-thread handles wrap either the existing Operation or an asynchronous Task.
// Cancellation itself is thread-safe inside Foundation/Swift concurrency.
final class ReaderRequest {
    private let cancellation: () -> Void
    init(_ operation: Operation) { cancellation = { operation.cancel() } }
    init(cancel: @escaping () -> Void) { cancellation = cancel }
    func cancel() { cancellation() }
}

struct PreviewPresentation: Identifiable {
    let id: ResourceID
    let url: URL
    let lease: FilesLease?
}
