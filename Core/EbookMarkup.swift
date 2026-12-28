import Foundation

struct MarkupSpan: Equatable { var range: NSRange; var bold: Bool; var italic: Bool }
struct MarkupDocument {
    var text = ""
    var images: [(offset: Int, path: String)] = []
    var anchors: [String: Int] = [:]
    var spans: [MarkupSpan] = []
}
enum EbookMarkup {
    static func parse(_ root: XMLNode, path: String) throws -> MarkupDocument {
        var output = MarkupDocument()
        let blocks: Set<String> = ["p", "div", "section", "article", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "pre", "tr", "title", "subtitle", "v"]
        func newline() { if !output.text.isEmpty && !output.text.hasSuffix("\n") { output.text += "\n\n" } }
        func walk(_ node: XMLNode) throws {
            if ["script", "style", "iframe", "object", "head", "audio", "video"].contains(node.name) { return }
            if blocks.contains(node.name) { newline() }
            if let id = node.attribute("id"), output.anchors[id] == nil { output.anchors[id] = output.text.utf16.count }
            if node.name == "br" { output.text += "\n"; return }
            if node.name == "img" || node.name == "image", let href = node.attribute("src") ?? node.attribute("href") {
                let target = try ArchivePath.resolve(href, relativeTo: path).path
                // Form feed gives inline media a stable, independently rendered page.
                output.text += "\u{000C}"
                output.images.append((output.text.utf16.count, target))
                output.text += "\u{FFFC}\u{000C}"
                return
            }
            let start = output.text.utf16.count
            for part in node.parts {
                switch part {
                case .text(let text): output.text += text
                case .element(let child): try walk(child)
                }
            }
            let bold = ["b", "strong", "h1", "h2", "h3", "title"].contains(node.name)
            let italic = ["i", "em", "emphasis"].contains(node.name)
            if bold || italic { output.spans.append(MarkupSpan(range: NSRange(location: start, length: output.text.utf16.count - start), bold: bold, italic: italic)) }
            if blocks.contains(node.name) { newline() }
        }
        try walk(root)
        guard output.text.utf8.count <= TextDecoder.maxBytes else { throw DocumentError.tooLarge }
        return output
    }
    static func markdown(_ text: String) -> MarkupDocument {
        // Preserve source text, including links, without executing or fetching it.
        var result = MarkupDocument()
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let heading = line.prefix(while: { $0 == "#" }).count
            let content = heading > 0 && heading <= 6 ? String(line.dropFirst(heading)).trimmingCharacters(in: .whitespaces) : String(line)
            let start = result.text.utf16.count
            result.text += content + "\n"
            if heading > 0 && heading <= 6 { result.spans.append(MarkupSpan(range: NSRange(location: start, length: content.utf16.count), bold: true, italic: false)) }
        }
        return result
    }
}
