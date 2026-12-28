import Foundation

struct ReadingProgress: Codable, Equatable {
    var realPage = 0
    var chapterIndex: Int?
    var characterOffset: Int?
    var pageFraction = 0.0
    var chapterID: String?
    var chapterOffset: Int?
}
struct Book: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var kind: ReaderKind
    var sourceName: String
    var fingerprint: String
    var pageCount: Int
    var imported: Date
    var lastRead: Date?
    var trashed = false
    var progress = ReadingProgress()
    var charset: TextCharset = .automatic
    var detectedWideCover: Bool?
    var comic: ComicMetadata?
    // Optional additions preserve synthesized decoding of every Stage 1 record.
    var mediaKind: MediaKind?
    var byteCount: Int64?
    var modified: Date?
}
struct ContentsEntry: Identifiable, Equatable {
    var id: Int
    var title: String
    var depth: Int
    var offset: Int
    var page: Int
}
enum DocumentError: Error { case unsupported, corrupt, encrypted, empty, tooLarge, invalidPath, unavailable, conflict }

enum LibraryIndex {
    static func validated(_ input: [Book]) throws -> [Book] {
        var ids = Set<UUID>()
        return try input.map { value in
            guard ids.insert(value.id).inserted, !value.sourceName.isEmpty,
                  value.sourceName != ".", value.sourceName != "..",
                  !value.sourceName.contains("/"), !value.sourceName.contains("\\"),
                  !value.sourceName.contains("\0"), value.pageCount >= 0 else { throw DocumentError.corrupt }
            var book = value
            book.progress.realPage = min(max(0, book.progress.realPage), max(0, book.pageCount - 1))
            book.progress.pageFraction = book.progress.pageFraction.isFinite ? ReaderRules.clamp(book.progress.pageFraction, 0, 1) : 0
            if let index = book.progress.chapterIndex, index < 0 { book.progress.chapterIndex = nil }
            if let offset = book.progress.characterOffset, offset < 0 { book.progress.characterOffset = nil }
            return book
        }
    }
}
