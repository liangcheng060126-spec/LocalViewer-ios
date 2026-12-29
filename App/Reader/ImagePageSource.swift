import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers

protocol ReaderPageSource: AnyObject {
    var pageCount: Int { get }
    var contents: [ContentsEntry] { get }
    func aspectRatio(page: Int) -> CGFloat
    func render(page: Int, target: CGSize) throws -> UIImage
    func textOffset(page: Int) -> Int?
    func page(forTextOffset offset: Int) -> Int
    func metadata(page: Int) -> [String: String]
}
extension ReaderPageSource {
    func textOffset(page: Int) -> Int? { nil }
    func page(forTextOffset offset: Int) -> Int { 0 }
    func metadata(page: Int) -> [String: String] { [:] }
}

final class ImagePageSource: ReaderPageSource {
    private let files: [URL]
    private var explicitPages: [String]?
    private var lease: FilesLease?
    private let archive: ZIPReader?
    private let pages: [ZIPEntry]
    private var aspects: [Int: CGFloat] = [:]
    let comic: ComicMetadata?
    var pageCount: Int { archive == nil ? files.count : pages.count }
    var contents: [ContentsEntry] { [] }
    static func supported(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }
    init(url: URL, sort: SortField = .name, descending: Bool = false) throws {
        if ["zip", "cbz"].contains(url.pathExtension.lowercased()) {
            let zip = try ZIPReader(url: url)
            archive = zip; files = []
            pages = zip.entries.filter { !$0.directory && $0.visible && Self.supported(URL(fileURLWithPath: $0.name)) }
                .sorted { a, b in
                    let order: ComparisonResult
                    if sort == .size, a.size != b.size { order = a.size < b.size ? .orderedAscending : .orderedDescending }
                    else if sort == .date, a.modified != b.modified { order = (a.modified ?? .distantPast) < (b.modified ?? .distantPast) ? .orderedAscending : .orderedDescending }
                    else { order = NaturalSort.compare(a.name, b.name) }
                    return order == (descending ? .orderedDescending : .orderedAscending)
                }
            if let metadata = zip.entries.first(where: { $0.visible && ($0.name as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }),
               let data = try? zip.data(for: metadata, limit: ComicInfoParser.maxBytes) { comic = ComicInfoParser.parse(data) }
            else { comic = nil }
        } else {
            archive = nil; pages = []
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else { throw DocumentError.unavailable }
            if directory.boolValue {
                guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { throw DocumentError.unavailable }
                var found: [URL] = []
                var metadata: URL?
                for case let file as URL in enumerator {
                    let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard values.isSymbolicLink != true else { throw DocumentError.invalidPath }
                    if values.isRegularFile == true, Self.supported(file) { found.append(file) }
                    if values.isRegularFile == true, file.lastPathComponent.lowercased() == "comicinfo.xml", metadata == nil || file.deletingLastPathComponent() == url { metadata = file }
                    guard found.count <= ZIPReader.maxEntries else { throw DocumentError.tooLarge }
                }
                let records = try found.map { file in (file, try file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])) }
                files = records.sorted { a, b in
                    let order: ComparisonResult
                    if sort == .size, a.1.fileSize != b.1.fileSize { order = (a.1.fileSize ?? 0) < (b.1.fileSize ?? 0) ? .orderedAscending : .orderedDescending }
                    else if sort == .date, a.1.contentModificationDate != b.1.contentModificationDate { order = (a.1.contentModificationDate ?? .distantPast) < (b.1.contentModificationDate ?? .distantPast) ? .orderedAscending : .orderedDescending }
                    else { order = NaturalSort.compare(a.0.path, b.0.path) }
                    return order == (descending ? .orderedDescending : .orderedAscending)
                }.map { $0.0 }
                comic = metadata.flatMap { Self.readMetadata($0) }
            } else { files = Self.supported(url) ? [url] : []; comic = nil }
        }
        guard pageCount > 0 else { throw DocumentError.empty }
        // Fail import early when the first image is not decodable.
        _ = try imageSource(page: 0)
    }
    init(plan: GalleryPlan, lease: FilesLease) throws {
        guard !plan.pages.isEmpty else { throw DocumentError.empty }
        files = plan.pages.map { lease.root.appendingPathComponent($0.id) }
        explicitPages = plan.pages.map(\.id); self.lease = lease
        archive = nil; pages = []; comic = nil
        // Do not decode page zero: a damaged first file must not block page five.
    }
    private func fileURL(_ page: Int) throws -> URL {
        guard files.indices.contains(page) else { throw DocumentError.corrupt }
        guard let explicit = explicitPages, let lease = lease else { return files[page] }
        let url = try lease.resolve(explicit[page])
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw DocumentError.invalidPath }
        guard (values.fileSize ?? 0) <= GalleryBudget.pageBytes else { throw DocumentError.tooLarge }
        return url
    }
    private static func readMetadata(_ url: URL) -> ComicMetadata? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            let size = try handle.seekToEnd()
            guard size > 0, size <= UInt64(ComicInfoParser.maxBytes) else { return nil }
            try handle.seek(toOffset: 0)
            guard let data = try handle.read(upToCount: ComicInfoParser.maxBytes), data.count == Int(size) else { return nil }
            return ComicInfoParser.parse(data)
        } catch { return nil }
    }
    private func imageSource(page: Int) throws -> CGImageSource {
        guard page >= 0, page < pageCount else { throw DocumentError.corrupt }
        let source: CGImageSource?
        if let archive = archive {
            let data = try archive.data(for: pages[page])
            source = CGImageSourceCreateWithData(data as CFData, nil)
        } else { source = CGImageSourceCreateWithURL(try fileURL(page) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) }
        guard let source = source, CGImageSourceGetCount(source) > 0 else { throw DocumentError.corrupt }
        return source
    }
    func aspectRatio(page: Int) -> CGFloat {
        if let cached = aspects[page] { return cached }
        guard let source = try? imageSource(page: page), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? NSNumber, let h = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              w.doubleValue > 0, h.doubleValue > 0 else { return 0.7 }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let ratio = CGFloat(w.doubleValue / h.doubleValue)
        let value = (5...8).contains(orientation) ? 1 / ratio : ratio
        aspects[page] = value; return value
    }
    func render(page: Int, target: CGSize) throws -> UIImage {
        let source = try imageSource(page: page)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 1
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 1
        let ratio = max(width, height) / max(1, min(width, height))
        let memoryLimit = Int(sqrt(24_000_000 * min(1000, max(1, ratio))))
        let limit = min(8192, min(memoryLimit, max(1, Int(ceil(max(target.width, target.height))))))
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                      kCGImageSourceThumbnailMaxPixelSize: limit, kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw DocumentError.corrupt }
        return UIImage(cgImage: image)
    }
    func metadata(page: Int) -> [String: String] {
        guard let source = try? imageSource(page: page) else { return [:] }
        return ReaderMetadata.image(source, name: archive == nil ? files[page].lastPathComponent : pages[page].name)
    }
}

enum PageSourceFactory {
    static func open(url: URL, kind: ReaderKind, charset: TextCharset, width: CGFloat = 360, height: CGFloat = 640, font: Int = 24, line: Int = 150, sort: SortField = .name, descending: Bool = false, epubImages: Bool = false, pdfPassword: String? = nil, textStyle: TextAppearance = TextAppearance(), isCancelled: @escaping () -> Bool = { false }) throws -> ReaderPageSource {
        let ext = url.pathExtension.lowercased()
        if ext == "epub" { return try EPUBPageSource(url: url, imagesOnly: epubImages, size: CGSize(width: width, height: height), font: font, line: line, style: textStyle, isCancelled: isCancelled) }
        if ["tar", "cbt"].contains(ext) { return try TARPageSource(url: url, sort: sort, descending: descending) }
        if ["html", "htm", "fb2", "md", "markdown"].contains(ext) {
            let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
            guard try handle.seekToEnd() <= UInt64(SafeXML.maxBytes) else { throw DocumentError.tooLarge }
            try handle.seek(toOffset: 0)
            let bytes = try handle.readToEnd() ?? Data()
            let markup: MarkupDocument
            if ["md", "markdown"].contains(ext) { markup = EbookMarkup.markdown(try TextDecoder.decode(bytes, preferred: charset).text) }
            else { markup = try EbookMarkup.parse(SafeXML.parse(bytes), path: url.lastPathComponent) }
            let chapters = try ChapterParser.parse(markup.text, isCancelled: isCancelled)
            return try TextPageSource(text: chapters.text, chapters: chapters.chapters, spans: markup.spans, size: CGSize(width: width, height: height), font: font, line: line, style: textStyle, isCancelled: isCancelled)
        }
        switch kind {
        case .image: return try ImagePageSource(url: url, sort: sort, descending: descending)
        case .pdf: return try PDFPageSource(url: url, password: pdfPassword)
        case .text: return try TextPageSource(url: url, charset: charset, size: CGSize(width: width, height: height), font: font, line: line, style: textStyle, isCancelled: isCancelled)
        }
    }
}
