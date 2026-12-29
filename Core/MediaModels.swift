import Foundation

enum SourceKind: String, Codable, CaseIterable { case imported, files, webDAV, smb, opds, plex, emby, jellyfin, navidrome }
enum MediaKind: String, Codable, CaseIterable {
    case directory, gallery, image, archive, pdf, text, epub, ebook, video, audio, playlist, disc, file
    static func classify(_ name: String, directory: Bool = false) -> MediaKind {
        if directory { return .directory }
        let leaf = name.split(separator: "/").last.map(String.init) ?? ""
        let suffix = leaf.lastIndex(of: ".").flatMap { $0 == leaf.startIndex ? nil : String(leaf[leaf.index(after: $0)...]).lowercased() } ?? ""
        switch suffix {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "avif": return .image
        case "zip", "cbz", "tar", "cbt": return .archive
        case "pdf": return .pdf
        case "txt": return .text
        case "epub": return .epub
        case "html", "htm", "md", "markdown", "fb2": return .ebook
        case "mp4", "m4v", "mov", "mkv", "avi", "flv", "ts", "webm", "rmvb", "rm", "wmv", "mts", "m2ts", "ogv": return .video
        case "mp3", "m4a", "aac", "wav", "flac", "aiff", "ogg", "opus", "alac", "ape", "wma", "dsf", "dff", "dts", "ac3", "eac3", "aif", "m4b": return .audio
        case "m3u", "m3u8", "pls", "cue": return .playlist
        case "iso": return .disc
        default: return .file
        }
    }
    var readerKind: ReaderKind? {
        switch self {
        case .image, .gallery, .archive: return .image
        case .pdf: return .pdf
        case .text, .epub, .ebook: return .text
        default: return nil
        }
    }
    var label: String { "media_" + rawValue }
}
struct ResourceID: Hashable, Codable {
    static let importedSource = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    let sourceID: UUID
    let objectID: String
    static func imported(_ id: UUID) -> ResourceID { ResourceID(sourceID: importedSource, objectID: id.uuidString) }
}
struct ResourceLocation: Hashable, Codable {
    let resource: ResourceID
    let relativePath: String
    var archiveMember: String?
    static func normalized(_ input: String) throws -> String {
        guard !input.hasPrefix("/"), !input.contains("\\"), !input.contains(":"), !input.contains("\0") else { throw DocumentError.invalidPath }
        guard !input.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == ".." || $0 == "." }) else { throw DocumentError.invalidPath }
        guard input.isEmpty || !input.split(separator: "/", omittingEmptySubsequences: false).contains("") else { throw DocumentError.invalidPath }
        return input.precomposedStringWithCanonicalMapping
    }
}
struct SourceCapabilities: OptionSet, Codable, Equatable {
    let rawValue: UInt32
    static let list = Self(rawValue: 1 << 0), read = Self(rawValue: 1 << 1), range = Self(rawValue: 1 << 2)
    static let download = Self(rawValue: 1 << 3), upload = Self(rawValue: 1 << 4), rename = Self(rawValue: 1 << 5)
    static let trash = Self(rawValue: 1 << 6), restore = Self(rawValue: 1 << 7), delete = Self(rawValue: 1 << 8)
    static let localReadOnly: Self = [.list, .read, .range, .download]
    static let imported: Self = [.list, .read, .range, .download, .trash, .restore, .delete]
}
enum SourceAvailability: String, Codable { case available, stale, revoked, offline }
struct LocalSource: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var bookmark: Data
    var availability: SourceAvailability
    var libraryRole: Bool
}
struct MediaItem: Codable, Identifiable, Equatable {
    var id: ResourceID { location.resource }
    var location: ResourceLocation
    var title: String
    var kind: MediaKind
    var sourceKind: SourceKind
    var size: Int64
    var modified: Date
    var capabilities: SourceCapabilities
    var book: Book?
    var hidden = false
    var trashed = false
    var parent: String { (location.relativePath as NSString).deletingLastPathComponent }
}
struct MediaProgress: Codable, Equatable {
    var reading = ReadingProgress()
    var pageCount = 0
    var chapterID: String?
    var playbackMilliseconds: Int64?
    var durationMilliseconds: Int64?
}
enum LegacyLibraryMigration {
    static func items(_ books: [Book]) throws -> [MediaItem] {
        try LibraryIndex.validated(books).map { book in
            let classified = MediaKind.classify(book.sourceName)
            let kind = book.mediaKind ?? (classified == .file && book.kind == .image ? .gallery : classified)
            return MediaItem(location: ResourceLocation(resource: .imported(book.id), relativePath: book.sourceName), title: book.title,
                             kind: kind, sourceKind: .imported, size: book.byteCount ?? 0,
                             modified: book.modified ?? book.imported, capabilities: .imported, book: book, trashed: book.trashed)
        }
    }
}
