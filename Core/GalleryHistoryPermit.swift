import Foundation

struct GalleryHistoryPermit: Sendable {
    let authorization: HistoryAuthorization
    let source: UUID
    let object: String
    let kind: String
    let generation: Int
    let hidden: Bool
    let trashed: Bool
    init(_ authorization: HistoryAuthorization, item: MediaItem) {
        self.authorization = authorization; source = item.id.sourceID; object = item.id.objectID
        kind = item.sourceKind.rawValue; generation = authorization.generation; hidden = item.hidden; trashed = item.trashed
    }
    var permits: Bool {
        guard let sourceKind = SourceKind(rawValue: kind) else { return false }
        let item = MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: source, objectID: object), relativePath: ""), title: "", kind: .gallery, sourceKind: sourceKind, size: 0, modified: .distantPast, capabilities: [.read], hidden: hidden, trashed: trashed)
        return authorization.permits(item, generation: generation)
    }
}
