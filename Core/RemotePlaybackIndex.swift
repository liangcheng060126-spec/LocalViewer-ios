import Foundation

// Stable descriptors deliberately omit cover/acquisition URLs and all auth.
struct RemotePlaybackDescriptor: Codable, Equatable {
    var sourceID: UUID
    var id: String
    var path: String
    var title: String
    var kind: MediaKind
    var size: Int64
    var modified: Date
    var author: String?
    var coverReference: String?
    init(_ entry: RemoteEntry, sourceID: UUID) throws {
        guard !entry.id.contains("?"), !entry.id.contains("://"), !entry.path.contains("?"), !entry.path.contains("://"), !entry.path.contains("\0") else { throw NetworkFailure.invalidAddress }
        self.sourceID = sourceID; id = entry.id; path = entry.path; title = entry.title; kind = entry.kind
        size = entry.size; modified = entry.modified; author = entry.author
        coverReference = entry.coverReference.flatMap { value in value.contains("://") || value.contains("?") ? nil : value }
        if coverReference == nil, let cover = entry.cover, cover.query == nil, cover.path.hasPrefix("/library/") { coverReference = cover.path }
    }
    var entry: RemoteEntry { RemoteEntry(id: id, title: title, path: path, kind: kind, size: size, modified: modified, author: author, coverReference: coverReference) }
    func item(source: NetworkSource) -> MediaItem {
        MediaItem(location: ResourceLocation(resource: ResourceID(sourceID: sourceID, objectID: id), relativePath: path), title: title, kind: kind, sourceKind: source.kind, size: size, modified: modified, capabilities: [.read, .range])
    }
}
