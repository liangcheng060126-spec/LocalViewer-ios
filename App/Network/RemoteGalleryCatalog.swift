import Foundation

struct RemoteGalleryListing { let entries: [RemoteEntry]; let pagination: GalleryPagination }

enum RemoteGalleryCatalog {
    static func complete(_ first: RemotePage, provider: any RemoteProvider, progress: GalleryPagination? = nil) async throws -> RemoteGalleryListing {
        var pagination = progress ?? GalleryPagination()
        if progress == nil { try pagination.append(count: first.entries.count, next: first.next?.absoluteString) }
        var entries = first.entries, next = first.next
        while let target = next {
            try Task.checkCancellation()
            guard pagination.count < GalleryBudget.listingCount, pagination.batches < GalleryBudget.listingBatches else { throw NetworkFailure.tooLarge }
            guard let http = provider as? HTTPRemoteProvider else { throw NetworkFailure.malformed }
            let page = try await http.nextPage(target)
            try pagination.append(count: page.entries.count, next: page.next?.absoluteString)
            entries += page.entries; next = page.next
        }
        try Task.checkCancellation()
        return RemoteGalleryListing(entries: entries, pagination: pagination)
    }
    static func persistentDirectory(_ path: String, kind: SourceKind) -> String? {
        if kind == .opds { return path.isEmpty ? "" : nil }
        if kind == .plex {
            guard path.hasPrefix("/library/"), !path.contains("?"), !path.contains("#") else { return nil }
            return String(path.dropFirst())
        }
        return try? ResourceLocation.normalized(path)
    }
}
