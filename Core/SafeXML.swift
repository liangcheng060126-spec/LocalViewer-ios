import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

enum XMLPart { case text(String), element(XMLNode) }
final class XMLNode {
    let name: String
    let attributes: [String: String]
    var parts: [XMLPart] = []
    init(name: String, attributes: [String: String]) { self.name = name.lowercased(); self.attributes = attributes }
    var children: [XMLNode] { parts.compactMap { if case .element(let node) = $0 { return node }; return nil } }
    var text: String { parts.map { switch $0 { case .text(let value): return value; case .element(let node): return node.text } }.joined() }
    func descendants(_ name: String) -> [XMLNode] { children.flatMap { ($0.name == name ? [$0] : []) + $0.descendants(name) } }
    func attribute(_ key: String) -> String? { attributes[key] ?? attributes.first(where: { $0.key.split(separator: ":").last.map(String.init) == key })?.value }
}
enum SafeXML {
    static let maxBytes = 4 * 1024 * 1024
    static func parse(_ data: Data, limit: Int = maxBytes) throws -> XMLNode {
        guard !data.isEmpty, data.count <= limit else { throw DocumentError.tooLarge }
        let declarations = String(decoding: data.filter { $0 != 0 }, as: UTF8.self).uppercased()
        guard !declarations.contains("<!DOCTYPE"), !declarations.contains("<!ENTITY") else { throw DocumentError.invalidPath }
        let delegate = TreeDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        #if canImport(Darwin)
        parser.externalEntityResolvingPolicy = .never
        #endif
        parser.delegate = delegate
        guard parser.parse(), !delegate.failed, delegate.stack.isEmpty, let root = delegate.root else { throw DocumentError.corrupt }
        return root
    }
}
private final class TreeDelegate: NSObject, XMLParserDelegate {
    var root: XMLNode?
    var stack: [XMLNode] = []
    var failed = false
    private var count = 0
    private var characters = 0
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        count += 1
        guard stack.count < 64, count <= 50_000, attributeDict.count <= 128 else { failed = true; parser.abortParsing(); return }
        let node = XMLNode(name: elementName, attributes: attributeDict)
        if let parent = stack.last { parent.parts.append(.element(node)) }
        else if root == nil { root = node }
        else { failed = true; parser.abortParsing(); return }
        stack.append(node)
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        characters += string.utf8.count
        guard characters <= SafeXML.maxBytes else { failed = true; parser.abortParsing(); return }
        stack.last?.parts.append(.text(string))
    }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self)) }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard stack.last?.name == elementName.lowercased() else { failed = true; parser.abortParsing(); return }
        stack.removeLast()
    }
    func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? { failed = true; parser.abortParsing(); return nil }
}
enum ArchivePath {
    static func resolve(_ reference: String, relativeTo file: String) throws -> (path: String, fragment: String?) {
        guard reference.utf8.count <= 4096, !reference.contains("?"), !reference.contains("\\"), !reference.contains(":"), !reference.hasPrefix("/"), !reference.contains("\0") else { throw DocumentError.invalidPath }
        let split = reference.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let decoded = String(split[0]).removingPercentEncoding, !decoded.contains("%"), !decoded.contains(":"), !decoded.contains("\\"), !decoded.hasPrefix("/"), !decoded.contains("\0") else { throw DocumentError.invalidPath }
        var components = decoded.isEmpty ? file.split(separator: "/").map(String.init) : file.split(separator: "/").dropLast().map(String.init)
        for part in decoded.split(separator: "/") {
            if part == "." { continue }
            if part == ".." { guard !components.isEmpty else { throw DocumentError.invalidPath }; components.removeLast() }
            else { components.append(String(part)) }
        }
        let path = components.joined(separator: "/")
        guard !path.isEmpty else { throw DocumentError.invalidPath }
        try ZIPReader.validatePath(path)
        return (path, split.count > 1 ? String(split[1]).removingPercentEncoding : nil)
    }
}
