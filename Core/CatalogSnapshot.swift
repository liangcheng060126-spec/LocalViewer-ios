import Foundation

struct CatalogProgress: Codable, Equatable { var id: ResourceID; var progress: MediaProgress }
struct CatalogSnapshot: Codable, Equatable {
    var schema = 1
    var sources: [LocalSource] = []
    var externalItems: [MediaItem] = []
    var favorites: [ResourceID] = []
    var history: [HistoryEntry] = []
    var progress: [CatalogProgress] = []
    var searches: [String] = []
    var folders: [String: FolderPreferences] = [:]
    var historyPolicy = HistoryPolicy()
    var privacy: PrivacyPolicy?
    var privacyPolicy: PrivacyPolicy { privacy ?? PrivacyPolicy() }
    func validated() throws -> CatalogSnapshot {
        guard schema == 1, Set(sources.map(\.id)).count == sources.count,
              Set(externalItems.map(\.id)).count == externalItems.count,
              Set(progress.map(\.id)).count == progress.count,
              Set(history.map(\.id)).count == history.count,
              Set(favorites).count == favorites.count,
              sources.count <= 1024, externalItems.count <= 200_000, history.count <= 50_000, searches.count <= 50 else { throw DocumentError.corrupt }
        let ids = Set(sources.map(\.id))
        for source in sources { guard source.bookmark.count <= 1024 * 1024, source.id != ResourceID.importedSource else { throw DocumentError.corrupt } }
        for item in externalItems {
            guard ids.contains(item.id.sourceID), item.sourceKind == .files, item.id.objectID == item.location.relativePath,
                  item.size >= 0, item.capabilities.intersection([.trash, .restore, .delete, .upload, .rename]).isEmpty else { throw DocumentError.corrupt }
            _ = try ResourceLocation.normalized(item.location.relativePath)
        }
        var safe = self
        safe.externalItems = try externalItems.map { value in var item = value; if let book = item.book { item.book = try LibraryIndex.validated([book]).first }; return item }
        safe.folders = folders.mapValues { value in var value = value; value.cellWidth = min(200, max(50, value.cellWidth)); return value }
        safe.progress = progress.map { entry in
            var entry = entry
            entry.progress.pageCount = min(50_000, max(0, entry.progress.pageCount))
            entry.progress.reading.realPage = min(max(0, entry.progress.reading.realPage), max(0, entry.progress.pageCount - 1))
            entry.progress.reading.pageFraction = ReaderRules.clamp(entry.progress.reading.pageFraction, 0, 1)
            if let offset = entry.progress.reading.characterOffset { entry.progress.reading.characterOffset = min(EPUBParser.maxTotalText, max(0, offset)) }
            if let offset = entry.progress.reading.chapterOffset { entry.progress.reading.chapterOffset = min(EPUBParser.maxTotalText, max(0, offset)) }
            if let position = entry.progress.playbackMilliseconds { entry.progress.playbackMilliseconds = min(MusicQueue.maximumMilliseconds, max(0, position)) }
            if let duration = entry.progress.durationMilliseconds { entry.progress.durationMilliseconds = min(MusicQueue.maximumMilliseconds, max(0, duration)) }
            return entry
        }
        return safe
    }
}
enum BookmarkRules {
    static func availability(resolved: Bool, stale: Bool, permission: Bool, exists: Bool) -> SourceAvailability {
        guard permission else { return .revoked }
        guard resolved, exists else { return .offline }
        return stale ? .stale : .available
    }
}
