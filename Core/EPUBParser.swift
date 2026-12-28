import Foundation

struct EPUBTOCEntry: Equatable { var title: String; var path: String; var fragment: String?; var depth: Int }
struct EPUBChapterAnchor: Equatable { var id: String; var offset: Int; var page: Int }
struct EPUBChapter {
    var id: String
    var path: String
    var title: String
    var markup: MarkupDocument
}
struct EPUBDocument {
    var title: String?
    var author: String?
    var chapters: [EPUBChapter]
    var toc: [EPUBTOCEntry]
    var imagePaths: [String] { chapters.flatMap { $0.markup.images.map(\.path) } }
    var hasBodyText: Bool { chapters.contains { !$0.markup.text.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
}
enum EPUBParser {
    static let maxTotalText = 32 * 1024 * 1024
    static func parse(_ archive: ZIPReader, isCancelled: () -> Bool = { false }) throws -> EPUBDocument {
        try parse(names: Set(archive.entries.filter { !$0.directory }.map(\.name)), isCancelled: isCancelled) { name in
            guard let entry = archive.entries.first(where: { $0.name == name }) else { throw DocumentError.corrupt }
            return try archive.data(for: entry, limit: SafeXML.maxBytes)
        }
    }
    static func parse(names: Set<String>, isCancelled: () -> Bool = { false }, read: (String) throws -> Data) throws -> EPUBDocument {
        if isCancelled() { throw CancellationError() }
        guard !names.contains("META-INF/encryption.xml"), !names.contains("META-INF/rights.xml") else { throw DocumentError.encrypted }
        let container = try SafeXML.parse(read("META-INF/container.xml"))
        guard container.name == "container", let root = container.descendants("rootfile").first,
              let opfPath = root.attribute("full-path") else { throw DocumentError.corrupt }
        let opfName = try ArchivePath.resolve(opfPath, relativeTo: "container.xml").path
        guard names.contains(opfName) else { throw DocumentError.corrupt }
        let opf = try SafeXML.parse(read(opfName))
        guard opf.name == "package" else { throw DocumentError.corrupt }
        let metadata = opf.children.first { $0.name == "metadata" }
        guard let manifest = opf.children.first(where: { $0.name == "manifest" }), let spine = opf.children.first(where: { $0.name == "spine" }) else { throw DocumentError.corrupt }
        var items: [String: (path: String, type: String, properties: String)] = [:]
        for node in manifest.children where node.name == "item" {
            if isCancelled() { throw CancellationError() }
            guard let id = node.attribute("id"), !id.isEmpty, items[id] == nil, let href = node.attribute("href"), let type = node.attribute("media-type") else { throw DocumentError.corrupt }
            let path = try ArchivePath.resolve(href, relativeTo: opfName).path
            guard names.contains(path) else { throw DocumentError.corrupt }
            items[id] = (path, type, node.attribute("properties") ?? "")
        }
        var chapters: [EPUBChapter] = [], total = 0
        var seen = Set<String>()
        for ref in spine.children where ref.name == "itemref" {
            if isCancelled() { throw CancellationError() }
            guard let id = ref.attribute("idref"), let item = items[id], seen.insert(id).inserted else { throw DocumentError.corrupt }
            guard chapters.count < 4096 else { throw DocumentError.tooLarge }
            let markup: MarkupDocument
            let title: String
            if item.type.hasPrefix("image/"), item.type != "image/svg+xml" {
                markup = MarkupDocument(text: "\u{FFFC}", images: [(0, item.path)], anchors: [:], spans: [])
                title = (item.path as NSString).lastPathComponent
            } else {
                guard ["application/xhtml+xml", "text/html", "image/svg+xml"].contains(item.type) else { throw DocumentError.unsupported }
                let bytes = try read(item.path); total += bytes.count
                guard total <= maxTotalText else { throw DocumentError.tooLarge }
                let html = try SafeXML.parse(bytes)
                title = html.descendants("title").first?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? id
                markup = try EbookMarkup.parse(html, path: item.path)
            }
            for image in markup.images {
                guard names.contains(image.path), items.values.contains(where: { $0.path == image.path && $0.type.hasPrefix("image/") }) else { throw DocumentError.corrupt }
            }
            chapters.append(EPUBChapter(id: id, path: item.path, title: title, markup: markup))
        }
        guard !chapters.isEmpty else { throw DocumentError.empty }
        var toc: [EPUBTOCEntry] = []
        if let nav = items.values.first(where: { $0.properties.split(separator: " ").contains("nav") }) {
            let html = try SafeXML.parse(read(nav.path))
            if let node = html.descendants("nav").first(where: { ($0.attribute("type") ?? "").split(separator: " ").contains("toc") }) ?? html.descendants("nav").first {
                func walk(_ element: XMLNode, depth: Int) throws {
                    if element.name == "a", let href = element.attribute("href") {
                        let target = try ArchivePath.resolve(href, relativeTo: nav.path)
                        guard chapters.contains(where: { $0.path == target.path }) else { return }
                        toc.append(EPUBTOCEntry(title: element.text.trimmingCharacters(in: .whitespacesAndNewlines), path: target.path, fragment: target.fragment, depth: max(0, depth - 1)))
                    }
                    for child in element.children { try walk(child, depth: depth + (child.name == "ol" ? 1 : 0)) }
                }
                try walk(node, depth: 0)
            }
        }
        if toc.isEmpty, let id = spine.attribute("toc"), let ncx = items[id] {
            let xml = try SafeXML.parse(read(ncx.path))
            func walk(_ node: XMLNode, depth: Int) throws {
                if node.name == "navpoint", let content = node.children.first(where: { $0.name == "content" }), let src = content.attribute("src") {
                    let target = try ArchivePath.resolve(src, relativeTo: ncx.path)
                    if chapters.contains(where: { $0.path == target.path }) {
                        toc.append(EPUBTOCEntry(title: node.children.first(where: { $0.name == "navlabel" })?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", path: target.path, fragment: target.fragment, depth: depth))
                    }
                }
                for child in node.children { try walk(child, depth: depth + (node.name == "navpoint" ? 1 : 0)) }
            }
            try walk(xml, depth: 0)
        }
        if toc.isEmpty { toc = chapters.map { EPUBTOCEntry(title: $0.title, path: $0.path, fragment: nil, depth: 0) } }
        return EPUBDocument(title: metadata?.children.first(where: { $0.name == "title" })?.text, author: metadata?.children.first(where: { $0.name == "creator" })?.text, chapters: chapters, toc: toc)
    }
}
