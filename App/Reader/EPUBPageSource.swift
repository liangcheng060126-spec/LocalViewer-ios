import Foundation
import UIKit
import ImageIO

enum ArchiveImageRenderer {
    static func source(_ data: Data) throws -> CGImageSource {
        guard data.count <= ZIPReader.maxPage, let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { throw DocumentError.corrupt }
        return source
    }
    static func aspect(_ data: Data) -> CGFloat {
        guard let source = try? source(data), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let width = properties[kCGImagePropertyPixelWidth] as? NSNumber, let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return 0.7 }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let ratio = CGFloat(width.doubleValue / max(1, height.doubleValue))
        return (5...8).contains(orientation) ? 1 / max(0.001, ratio) : ratio
    }
    static func render(_ data: Data, target: CGSize) throws -> UIImage {
        let source = try source(data)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 1
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 1
        let ratio = max(width, height) / max(1, min(width, height))
        let memoryLimit = Int(sqrt(24_000_000 * min(1000, max(1, ratio))))
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: min(memoryLimit, min(8192, max(1, Int(max(target.width, target.height))))), kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw DocumentError.corrupt }
        return UIImage(cgImage: image)
    }
}
final class EPUBPageSource: ReaderPageSource {
    let archive: ZIPReader
    let document: EPUBDocument
    let textSource: TextPageSource?
    let contents: [ContentsEntry]
    let chapterAnchors: [EPUBChapterAnchor]
    private let images: [String]
    private let imagePages: [Int: String]
    var pageCount: Int { textSource?.pageCount ?? images.count }
    init(url: URL, imagesOnly: Bool, size: CGSize, font: Int, line: Int, style: TextAppearance = TextAppearance(), isCancelled: @escaping () -> Bool) throws {
        archive = try ZIPReader(url: url)
        document = try EPUBParser.parse(archive, isCancelled: isCancelled)
        images = document.imagePaths
        if imagesOnly || !document.hasBodyText {
            guard !images.isEmpty else { throw DocumentError.empty }
            textSource = nil; imagePages = [:]
            var page = 0
            let imageCount = images.count
            let chapters = document.chapters
            contents = chapters.enumerated().map { index, chapter in
                defer { page += chapter.markup.images.count }
                return ContentsEntry(id: index, title: chapter.title, depth: 0, offset: 0, page: min(max(0, imageCount - 1), page))
            }
            var cursor = 0
            chapterAnchors = chapters.map { chapter in defer { cursor += chapter.markup.images.count }; return EPUBChapterAnchor(id: chapter.id, offset: 0, page: cursor) }
        } else {
            var text = "", spans: [MarkupSpan] = [], positions: [(Int, String)] = [], starts: [String: Int] = [:], anchors: [String: Int] = [:]
            for chapter in document.chapters {
                if isCancelled() { throw CancellationError() }
                let start = text.utf16.count; starts[chapter.path] = start
                for (id, offset) in chapter.markup.anchors { anchors[chapter.path + "#" + id] = start + offset }
                positions += chapter.markup.images.map { (start + $0.offset, $0.path) }
                spans += chapter.markup.spans.map { MarkupSpan(range: NSRange(location: start + $0.range.location, length: $0.range.length), bold: $0.bold, italic: $0.italic) }
                text += chapter.markup.text + "\u{000C}"
            }
            let chapters = document.toc.enumerated().map { index, entry in
                ContentsEntry(id: index, title: entry.title, depth: entry.depth, offset: entry.fragment.flatMap { anchors[entry.path + "#" + $0] } ?? starts[entry.path] ?? 0, page: 0)
            }
            let source = try TextPageSource(text: text, chapters: chapters, spans: spans, size: size, font: font, line: line, style: style, isCancelled: isCancelled)
            textSource = source; contents = source.contents
            chapterAnchors = document.chapters.map { chapter in let offset = starts[chapter.path] ?? 0; return EPUBChapterAnchor(id: chapter.id, offset: offset, page: source.page(forTextOffset: offset)) }
            var mapping: [Int: String] = [:]
            for (offset, path) in positions { mapping[source.page(forTextOffset: offset)] = path }
            imagePages = mapping
        }
    }
    private func data(_ path: String) throws -> Data {
        guard let entry = archive.entries.first(where: { $0.name == path }) else { throw DocumentError.corrupt }
        return try archive.data(for: entry)
    }
    private func image(_ page: Int) -> String? { textSource == nil ? (images.indices.contains(page) ? images[page] : nil) : imagePages[page] }
    func render(page: Int, target: CGSize) throws -> UIImage {
        if let path = image(page) { return try ArchiveImageRenderer.render(data(path), target: target) }
        guard let text = textSource else { throw DocumentError.corrupt }; return try text.render(page: page, target: target)
    }
    func aspectRatio(page: Int) -> CGFloat { if let path = image(page), let data = try? data(path) { return ArchiveImageRenderer.aspect(data) }; return textSource?.aspectRatio(page: page) ?? 0.7 }
    func textOffset(page: Int) -> Int? { textSource?.textOffset(page: page) }
    func page(forTextOffset offset: Int) -> Int { textSource?.page(forTextOffset: offset) ?? 0 }
    func metadata(page: Int) -> [String: String] {
        guard let path = image(page), let data = try? data(path), let source = try? ArchiveImageRenderer.source(data) else { return [:] }
        return ReaderMetadata.image(source, name: path)
    }
}
final class TARPageSource: ReaderPageSource {
    private let archive: TARReader
    private let entries: [TAREntry]
    let comic: ComicMetadata?
    var pageCount: Int { entries.count }
    var contents: [ContentsEntry] { [] }
    init(url: URL, sort: SortField = .name, descending: Bool = false) throws {
        archive = try TARReader(url: url)
        entries = archive.entries.filter { !$0.directory && ImagePageSource.supported(URL(fileURLWithPath: $0.name)) }.sorted { a, b in
            let order: ComparisonResult
            if sort == .size, a.size != b.size { order = a.size < b.size ? .orderedAscending : .orderedDescending }
            else if sort == .date, a.modified != b.modified { order = a.modified < b.modified ? .orderedAscending : .orderedDescending }
            else { order = NaturalSort.compare(a.name, b.name) }
            return order == (descending ? .orderedDescending : .orderedAscending)
        }
        if let entry = archive.entries.first(where: { ($0.name as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }), entry.size <= ComicInfoParser.maxBytes { comic = ComicInfoParser.parse(try archive.data(for: entry)) } else { comic = nil }
        guard !entries.isEmpty else { throw DocumentError.empty }
    }
    func render(page: Int, target: CGSize) throws -> UIImage { guard entries.indices.contains(page) else { throw DocumentError.corrupt }; return try ArchiveImageRenderer.render(archive.data(for: entries[page]), target: target) }
    func aspectRatio(page: Int) -> CGFloat { guard entries.indices.contains(page), let data = try? archive.data(for: entries[page]) else { return 0.7 }; return ArchiveImageRenderer.aspect(data) }
}
