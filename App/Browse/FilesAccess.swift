import Foundation
import CryptoKit

enum FilesAccessFailure: Error { case stale }
// The immutable lease owns precisely one balanced security-scope lifetime.
final class FilesLease: @unchecked Sendable {
    let root: URL
    private let scoped: Bool
    init(_ url: URL) { root = url; scoped = url.startAccessingSecurityScopedResource() }
    deinit { if scoped { root.stopAccessingSecurityScopedResource() } }
    func resolve(_ relative: String) throws -> URL {
        _ = try ResourceLocation.normalized(relative)
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let target = relative.isEmpty ? base : base.appendingPathComponent(relative).standardizedFileURL
        guard target == base || target.path.hasPrefix(base.path + "/") else { throw DocumentError.invalidPath }
        var component = base
        for part in relative.split(separator: "/") {
            component.appendPathComponent(String(part))
            guard try component.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw DocumentError.invalidPath }
        }
        return target
    }
}
actor FilesAccess {
    func authorize(_ url: URL, replacing id: UUID? = nil, libraryRole: Bool = true) throws -> LocalSource {
        let lease = FilesLease(url)
        guard try lease.root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]).isDirectory == true,
              try lease.root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw DocumentError.invalidPath }
        let bookmark = try lease.root.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        return LocalSource(id: id ?? UUID(), name: url.lastPathComponent, bookmark: bookmark, availability: .available, libraryRole: libraryRole)
    }
    func lease(_ source: LocalSource) throws -> (lease: FilesLease, source: LocalSource) {
        var stale = false
        let url = try URL(resolvingBookmarkData: source.bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        let lease = FilesLease(url)
        guard try lease.root.resourceValues(forKeys: [.isDirectoryKey, .isReadableKey]).isDirectory == true,
              FileManager.default.isReadableFile(atPath: lease.root.path) else { throw DocumentError.unavailable }
        var updated = source
        if stale {
            updated.availability = .stale
            do { updated.bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) }
            catch { throw FilesAccessFailure.stale }
        }
        updated.availability = .available
        return (lease, updated)
    }
    func scan(_ source: LocalSource) throws -> (LocalSource, [MediaItem]) {
        let resolved = try lease(source), root = resolved.lease.root
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        var enumerationError: Error?
        guard let iterator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles], errorHandler: { _, error in enumerationError = error; return false }) else { throw DocumentError.unavailable }
        var items: [MediaItem] = []
        for case let url as URL in iterator {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true { iterator.skipDescendants(); continue }
            guard values.isDirectory == true || values.isRegularFile == true else { continue }
            guard items.count < 50_000 else { throw DocumentError.tooLarge }
            let relative = try ResourceLocation.normalized(String(url.path.dropFirst(root.path.count + 1)))
            _ = try resolved.lease.resolve(relative)
            var kind = MediaKind.classify(url.lastPathComponent, directory: values.isDirectory == true)
            var folderComic: ComicMetadata?
            if values.isDirectory == true {
                let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]).filter { child in
                    guard let attributes = try? child.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]) else { return false }
                    return attributes.isSymbolicLink != true && attributes.isRegularFile == true
                }
                if children.contains(where: { MediaKind.classify($0.lastPathComponent) == .image }) { kind = .gallery }
                if let metadata = children.first(where: { $0.lastPathComponent.lowercased() == "comicinfo.xml" }) {
                    let safe = try resolved.lease.resolve(String(metadata.path.dropFirst(root.path.count + 1)))
                    let handle = try FileHandle(forReadingFrom: safe); defer { try? handle.close() }
                    if try handle.seekToEnd() <= UInt64(ComicInfoParser.maxBytes) { try handle.seek(toOffset: 0); folderComic = ComicInfoParser.parse(try handle.readToEnd() ?? Data()) }
                }
            }
            let id = ResourceID(sourceID: source.id, objectID: relative)
            var book: Book?
            if let reader = kind.readerKind {
                let digest = Array(SHA256.hash(data: Data((source.id.uuidString + ":" + relative).utf8)).prefix(16))
                let uuid = UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7], digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]))
                book = Book(id: uuid, title: url.deletingPathExtension().lastPathComponent, kind: reader, sourceName: url.lastPathComponent, fingerprint: id.objectID, pageCount: 0, imported: values.contentModificationDate ?? Date(timeIntervalSince1970: 0))
                book?.comic = folderComic
                if ["cbz", "zip"].contains(url.pathExtension.lowercased()), let zip = try? ZIPReader(url: url), let metadata = zip.entries.first(where: { ($0.name as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }), let data = try? zip.data(for: metadata, limit: ComicInfoParser.maxBytes) { book?.comic = ComicInfoParser.parse(data) }
            }
            items.append(MediaItem(location: ResourceLocation(resource: id, relativePath: relative), title: book?.comic?.title ?? book?.title ?? url.lastPathComponent, kind: kind, sourceKind: .files, size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate ?? Date(timeIntervalSince1970: 0), capabilities: .localReadOnly, book: book))
        }
        if let error = enumerationError { throw error }
        return (resolved.source, items)
    }
}
