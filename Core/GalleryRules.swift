import Foundation

struct GalleryPage: Equatable, Sendable {
    let id: String
    let name: String
    let size: Int64
    let modified: Date
    let originalIndex: Int
}
enum GalleryOrder: Equatable, Sendable {
    case server
    case sorted(SortField, descending: Bool)
}
struct GalleryPlan: Equatable, Sendable {
    var pages: [GalleryPage]
    var startIndex: Int
    var fraction: Double
    var order: GalleryOrder
}
enum GalleryBudget {
    static let pageBytes = 64 * 1024 * 1024
    static let thumbnailBytes = 2 * 1024 * 1024
    static let originalDiskBytes = 256 * 1024 * 1024
    static let originalCount = 256
    static let thumbnailMemoryBytes = 16 * 1024 * 1024
    static let thumbnailDiskBytes = 32 * 1024 * 1024
    static let thumbnailCount = 512
    static let thumbnailPixels = 320
    static let listingCount = 20_000
    static let listingBatches = 200
    static func validate(count: Int, expected: Int64?, limit: Int) throws {
        guard count > 0 else { throw NetworkFailure.changed }
        guard count <= limit, expected.map({ $0 <= Int64(limit) }) ?? true else { throw NetworkFailure.tooLarge }
        guard expected.map({ $0 <= 0 || $0 == Int64(count) }) ?? true else { throw NetworkFailure.changed }
    }
}
enum GalleryRules {
    static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
    static func visible(_ path: String) -> Bool { !path.split(separator: "/").contains { $0.hasPrefix(".") } }
    static func catalog(_ entries: [RemoteEntry], kind: SourceKind, preferences: FolderPreferences) -> [RemoteEntry] {
        var seen = Set<String>()
        let filesystem = kind == .webDAV || kind == .smb
        let values = entries.filter {
            BrowserRules.accepts($0.kind, mode: preferences.mode) && ($0.kind != .image || $0.capabilities.contains(.read)) && (!filesystem || visible($0.path)) && seen.insert($0.id).inserted
        }
        guard filesystem else { return values }
        let pages = values.enumerated().map { index, entry in
            GalleryPage(id: entry.id, name: (entry.path as NSString).lastPathComponent, size: entry.size, modified: entry.modified, originalIndex: index)
        }
        return sorted(pages, order: .sorted(preferences.field, descending: preferences.reversed)).map { values[$0.originalIndex] }
    }
    static func remote(_ entries: [RemoteEntry], directory: String?, kind: SourceKind) -> [GalleryPage] {
        var seen = Set<String>()
        return entries.enumerated().compactMap { index, entry in
            guard entry.kind == .image, entry.capabilities.contains(.read), !entry.id.isEmpty else { return nil }
            if kind == .webDAV || kind == .smb {
                guard let path = try? ResourceLocation.normalized(entry.path), visible(path),
                      directory.map({ parent(path) == $0 }) ?? true else { return nil }
            }
            guard seen.insert(entry.id).inserted else { return nil }
            return GalleryPage(id: entry.id, name: [.webDAV, .smb].contains(kind) ? entry.imageFilename : (entry.title as NSString).lastPathComponent, size: entry.size, modified: entry.modified, originalIndex: index)
        }
    }
    static func files(_ items: [MediaItem], source: UUID, directory: String, preferences: FolderPreferences, favorites: Set<ResourceID>) -> [GalleryPage] {
        var seen = Set<ResourceID>()
        let selected = items.filter {
            $0.id.sourceID == source && $0.sourceKind == .files && $0.kind == .image &&
            $0.location.archiveMember == nil && !$0.hidden && !$0.trashed && visible($0.location.relativePath) &&
            $0.capabilities.contains(.read) && $0.parent == directory && seen.insert($0.id).inserted
        }
        return BrowserRules.sorted(selected, preferences: preferences, favorites: favorites).enumerated().map { index, item in
            GalleryPage(id: item.id.objectID, name: (item.location.relativePath as NSString).lastPathComponent, size: item.size, modified: item.modified, originalIndex: index)
        }
    }
    static func sorted(_ pages: [GalleryPage], order: GalleryOrder) -> [GalleryPage] {
        guard case .sorted(let field, let descending) = order else { return pages.sorted { $0.originalIndex < $1.originalIndex } }
        return pages.sorted { a, b in
            var comparison: ComparisonResult
            switch field {
            case .name: comparison = NaturalSort.compare(a.name, b.name)
            case .date: comparison = a.modified == b.modified ? .orderedSame : a.modified < b.modified ? .orderedAscending : .orderedDescending
            case .size: comparison = a.size == b.size ? .orderedSame : a.size < b.size ? .orderedAscending : .orderedDescending
            }
            if comparison == .orderedSame { comparison = NaturalSort.compare(a.name, b.name) }
            if comparison == .orderedSame { comparison = a.id == b.id ? .orderedSame : a.id < b.id ? .orderedAscending : .orderedDescending }
            return comparison == (descending ? .orderedDescending : .orderedAscending)
        }
    }
    static func plan(_ pages: [GalleryPage], order: GalleryOrder, selectedID: String? = nil, saved: ReadingProgress? = nil, anchor: (String) -> String = { $0 }) throws -> GalleryPlan {
        let ordered = sorted(pages, order: order)
        guard !ordered.isEmpty else { throw DocumentError.empty }
        let start: Int
        if let selectedID = selectedID {
            guard let index = ordered.firstIndex(where: { $0.id == selectedID }) else { throw NetworkFailure.changed }
            start = index
        } else if let id = saved?.chapterID, id.hasPrefix("img-v1-"), let index = ordered.firstIndex(where: { anchor($0.id) == id }) { start = index }
        else { start = min(max(0, saved?.realPage ?? 0), ordered.count - 1) }
        return GalleryPlan(pages: ordered, startIndex: start, fraction: selectedID == nil ? ReaderRules.clamp(saved?.pageFraction ?? 0, 0, 1) : 0, order: order)
    }
    static func key(source: UUID, kind: SourceKind, directory: String) throws -> ResourceID {
        guard source != ResourceID.importedSource, [.files, .webDAV, .smb, .opds, .plex].contains(kind),
              !directory.contains("?"), !directory.contains("#"), !directory.contains("%"),
              !directory.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              try ResourceLocation.normalized(directory) == directory else { throw DocumentError.invalidPath }
        guard kind != .opds || directory.isEmpty,
              kind != .plex || directory.isEmpty || directory.hasPrefix("library/") else { throw DocumentError.invalidPath }
        let object = "gallery:v1:" + kind.rawValue + ":" + directory
        guard object.utf8.count <= 8192 else { throw DocumentError.invalidPath }
        return ResourceID(sourceID: source, objectID: object)
    }
    static func parse(_ id: ResourceID, kind expected: SourceKind? = nil) throws -> (kind: SourceKind, directory: String) {
        let pieces = id.objectID.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard pieces.count == 4, pieces[0] == "gallery", pieces[1] == "v1", let kind = SourceKind(rawValue: String(pieces[2])),
              expected.map({ $0 == kind }) ?? true else { throw DocumentError.invalidPath }
        let directory = String(pieces[3])
        guard try key(source: id.sourceID, kind: kind, directory: directory) == id else { throw DocumentError.invalidPath }
        return (kind, directory)
    }
    static func aspect(width: Double, height: Double, orientation: Int) -> Double? {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        return (5...8).contains(orientation) ? height / width : width / height
    }
    static func focus(pages: [Int], current: Int) -> Int? { pages.contains(current) ? current : pages.min() }
}

struct GalleryPagination {
    private(set) var count = 0
    private(set) var batches = 0
    private var tokens = Set<String>()
    mutating func append(count added: Int, next: String?) throws {
        guard added >= 0, added <= GalleryBudget.listingCount - count, batches < GalleryBudget.listingBatches else { throw NetworkFailure.tooLarge }
        if let next = next {
            guard added > 0 || batches == 0, tokens.insert(next).inserted else { throw NetworkFailure.changed }
        }
        count += added; batches += 1
    }
}
