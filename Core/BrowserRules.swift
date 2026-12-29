import Foundation

enum SortField: String, Codable, CaseIterable, Sendable { case name, date, size; var label: String { "sort_" + rawValue } }
enum CoverRatio: String, Codable, CaseIterable { case portrait, galleryPortrait, square, natural; var label: String { "ratio_" + rawValue } }
enum SubtitleMode: String, Codable, CaseIterable { case info, filename, author, series; var label: String { "subtitle_" + rawValue } }
enum BrowseMode: Int, Codable, CaseIterable {
    case gallery, media, video, folders, documents, automatic, music
    static let displayOrder: [BrowseMode] = [.automatic, .media, .gallery, .music, .video, .documents, .folders]
}
struct FolderPreferences: Codable, Equatable {
    var field: SortField = .name
    var descending: [String: Bool] = [:]
    var grid = true
    var ratio: CoverRatio = .square
    var subtitle: SubtitleMode = .info
    var cellWidth = 100
    var favoritesFirst = true
    var mode: BrowseMode = .automatic
    var reversed: Bool { descending[field.rawValue] ?? false }
    static func key(source: UUID, directory: String) throws -> String { source.uuidString + ":" + (try ResourceLocation.normalized(directory)) }
    static func validateKey(_ key: String) throws {
        guard key.utf8.count <= 8192, !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw BackupFailure.invalid }
        if key == "trash" { return }
        let pieces = key.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard pieces.count == 2 else { throw BackupFailure.invalid }
        let context = String(pieces[0]), suffix = String(pieces[1])
        if context == "series" { guard !suffix.isEmpty else { throw BackupFailure.invalid }; return }
        if context == "history" { guard Int(suffix).flatMap(HistoryCategory.init(rawValue:)) != nil else { throw BackupFailure.invalid }; return }
        if context == "library" {
            let values = suffix.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard values.count == 4, ["true", "false"].contains(values[0]), ["true", "false"].contains(values[1]),
                  Int(values[2]).map({ (0...3).contains($0) }) == true, ["true", "false"].contains(values[3]) else { throw BackupFailure.invalid }
            return
        }
        guard UUID(uuidString: context) != nil, try ResourceLocation.normalized(suffix) == suffix else { throw BackupFailure.invalid }
    }
}
enum NaturalSort {
    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        a.compare(b, options: [.numeric, .caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
enum BrowserRules {
    static func accepts(_ kind: MediaKind, mode: BrowseMode) -> Bool {
        if kind == .directory { return true }
        switch mode {
        case .automatic: return true
        case .gallery: return [.gallery, .image, .archive].contains(kind)
        case .media: return [.image, .gallery, .video, .audio].contains(kind)
        case .video: return kind == .video
        case .folders: return false
        case .documents: return [.pdf, .text, .epub, .ebook].contains(kind)
        case .music: return [.audio, .playlist].contains(kind)
        }
    }
    static func sorted(_ items: [MediaItem], preferences: FolderPreferences, favorites: Set<ResourceID> = []) -> [MediaItem] {
        items.sorted { a, b in
            if preferences.favoritesFirst, favorites.contains(a.id) != favorites.contains(b.id) { return favorites.contains(a.id) }
            let comparison: ComparisonResult
            switch preferences.field {
            case .name: comparison = NaturalSort.compare(a.title, b.title)
            case .date: comparison = a.modified == b.modified ? .orderedSame : a.modified < b.modified ? .orderedAscending : .orderedDescending
            case .size: comparison = a.size == b.size ? .orderedSame : a.size < b.size ? .orderedAscending : .orderedDescending
            }
            if comparison == .orderedSame {
                let tie = NaturalSort.compare(a.title, b.title)
                if tie != .orderedSame { return tie == (preferences.reversed ? .orderedDescending : .orderedAscending) }
                let x = a.id.sourceID.uuidString + a.id.objectID, y = b.id.sourceID.uuidString + b.id.objectID
                return x < y
            }
            return comparison == (preferences.reversed ? .orderedDescending : .orderedAscending)
        }
    }
}
enum HistoryCategory: Int, Codable, CaseIterable {
    case standard = 0, ebooks = 1, all = 2, galleries = 3, videos = 4, music = 5, files = 6, opds = 7, servers = 8
    static let displayOrder: [HistoryCategory] = [.standard, .galleries, .videos, .music, .ebooks, .files, .opds, .servers, .all]
    var label: String { "history_category_\(rawValue)" }
}
struct HistoryEntry: Codable, Identifiable, Equatable {
    var id: ResourceID
    var date: Date
    var directory: Bool
}
struct HistoryPolicy: Codable, Equatable {
    var enabled = true
    var recordDirectories = true
    var recordSearches = true
    var enabledMask = 0x1FE
    var defaultMask = 504
    var defaultCategory: HistoryCategory = .standard
    var excludedSources: [SourceKind]?
    var excludedSourceIDs: [UUID]?
    var recordHidden: Bool?
    func permits(_ item: MediaItem) -> Bool {
        enabled && !item.trashed && (!item.hidden || recordHidden == true) &&
        !(excludedSources ?? []).contains(item.sourceKind) &&
        !(excludedSourceIDs ?? []).contains(item.id.sourceID) &&
        (item.kind != .directory || recordDirectories) &&
        enabledMask & (1 << HistoryRules.category(item).rawValue) != 0 &&
        enabledMask & (1 << HistoryRules.contentCategory(item.kind).rawValue) != 0
    }
}
enum HistoryRules {
    static func contentCategory(_ kind: MediaKind) -> HistoryCategory {
        switch kind {
        case .gallery, .image, .archive: return .galleries
        case .video: return .videos
        case .audio, .playlist: return .music
        case .text, .epub, .ebook, .pdf: return .ebooks
        default: return .files
        }
    }
    static func category(_ item: MediaItem) -> HistoryCategory {
        switch item.sourceKind {
        case .opds: return .opds
        case .plex, .emby, .jellyfin: return .servers
        case .navidrome: return .music
        default: break
        }
        switch item.kind {
        case .gallery, .image, .archive: return .galleries
        case .video: return .videos
        case .audio, .playlist: return .music
        case .text, .epub, .ebook, .pdf: return .ebooks
        default: return .files
        }
    }
    static func matches(_ item: MediaItem, category: HistoryCategory, mask: Int = 504) -> Bool {
        guard !item.hidden, !item.trashed else { return false }
        if category == .all { return true }
        let actual = self.category(item)
        return category == .standard ? mask & (1 << actual.rawValue) != 0 : actual == category
    }
}
enum SearchRules {
    static func matches(_ item: MediaItem, query: String) -> Bool {
        let words = query.split(whereSeparator: { $0.isWhitespace }).prefix(32)
        let haystack = [item.title, item.location.relativePath, item.book?.comic?.series ?? "", item.book?.comic?.writer ?? ""].joined(separator: " ")
        return words.allSatisfy { haystack.range(of: String($0), options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
    static func remember(_ query: String, in values: [String], enabled: Bool) -> [String] {
        let value = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
        guard enabled, !value.isEmpty else { return values }
        return Array(([value] + values.filter { $0.caseInsensitiveCompare(value) != .orderedSame }).prefix(50))
    }
}
enum SelectionAction: String, CaseIterable { case favorite, share, export, trash, restore, delete }
enum SelectionRules {
    static func permits(_ action: SelectionAction, item: MediaItem) -> Bool {
        guard !item.hidden, !item.id.objectID.hasPrefix("gallery:v1:"), !item.id.objectID.hasPrefix("session-gallery-") else { return false }
        switch action {
        case .favorite: return !item.trashed && item.capabilities.contains(.read)
        case .share, .export: return !item.trashed && item.capabilities.contains(.download)
        case .trash: return !item.trashed && item.sourceKind == .imported && item.capabilities.contains(.trash)
        case .restore: return item.trashed && item.sourceKind == .imported && item.capabilities.contains(.restore)
        case .delete: return item.trashed && item.sourceKind == .imported && item.capabilities.contains(.delete)
        }
    }
    static func eligible(_ action: SelectionAction, items: [MediaItem]) -> [MediaItem] { items.filter { permits(action, item: $0) } }
}
