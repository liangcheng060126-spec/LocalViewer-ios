import Foundation

enum OPDSParser {
    static func searchURL(_ template: URL, term: String) throws -> URL {
        guard term.utf8.count <= 4096, let encoded = term.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) else { throw NetworkFailure.invalidAddress }
        var value = template.absoluteString
        for marker in ["{searchTerms}", "%7BsearchTerms%7D", "{query}", "%7Bquery%7D"] { value = value.replacingOccurrences(of: marker, with: encoded, options: .caseInsensitive) }
        for marker in ["{?query}", "%7B?query%7D", "{?searchTerms}", "%7B?searchTerms%7D"] { value = value.replacingOccurrences(of: marker, with: "?query=" + encoded, options: .caseInsensitive) }
        guard !value.contains("%7B"), !value.contains("{") else { throw NetworkFailure.malformed }
        if value == template.absoluteString {
            guard var parts = URLComponents(url: template, resolvingAgainstBaseURL: false) else { throw NetworkFailure.invalidAddress }
            parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: "query", value: term)]
            guard let url = parts.url else { throw NetworkFailure.invalidAddress }; return url
        }
        guard let url = URL(string: value) else { throw NetworkFailure.invalidAddress }; return url
    }
    static func openSearch(_ data: Data, base: URL) throws -> URL {
        let root = try SafeXML.parse(data)
        guard root.name == "opensearchdescription",
              let node = root.children.first(where: { $0.name == "url" && ($0.attribute("type")?.contains("atom+xml") == true || $0.attribute("type")?.contains("opds+json") == true) }),
              let template = link(node.attribute("template"), base: base) else { throw NetworkFailure.malformed }
        return template
    }
    static func mediaKind(_ url: URL, mime: String?) -> MediaKind {
        let known = MediaKind.classify(url.lastPathComponent)
        if known != .file { return known }
        switch mime?.lowercased().split(separator: ";").first.map(String.init) {
        case "application/epub+zip": return .epub
        case "application/pdf": return .pdf
        case "application/x-cbz", "application/vnd.comicbook+zip", "application/zip": return .archive
        case "text/plain": return .text
        case "image/jpeg", "image/png", "image/webp": return .image
        default: return .file
        }
    }
    static func link(_ value: String?, base: URL) -> URL? {
        guard let value = value, let url = URL(string: value.replacingOccurrences(of: "{", with: "%7B").replacingOccurrences(of: "}", with: "%7D"), relativeTo: base)?.absoluteURL,
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.user == nil, url.password == nil else { return nil }
        return url
    }
    static func parse(_ data: Data, base: URL) throws -> RemotePage {
        guard data.count <= SafeXML.maxBytes else { throw NetworkFailure.tooLarge }
        if data.first(where: { ![9, 10, 13, 32].contains($0) }) == 123 { return try json(data, base: base) }
        let root = try SafeXML.parse(data)
        guard root.name == "feed" || root.name == "entry" else { throw NetworkFailure.malformed }
        func links(_ node: XMLNode) -> [XMLNode] { node.children.filter { $0.name == "link" } }
        let entries = root.name == "entry" ? [root] : root.children.filter { $0.name == "entry" }
        let values: [RemoteEntry] = try entries.map { node in
            let all = links(node)
            let acquire = all.first { ($0.attribute("rel") ?? "").hasPrefix("http://opds-spec.org/acquisition") }
            let navigation = all.first { ($0.attribute("type") ?? "").contains("atom+xml") || ($0.attribute("type") ?? "").contains("opds+json") }
            guard let target = link((acquire ?? navigation)?.attribute("href"), base: base) else { throw NetworkFailure.malformed }
            let title = node.children.first { $0.name == "title" }?.text ?? target.lastPathComponent
            let id = node.children.first { $0.name == "id" }?.text.nonEmpty ?? target.absoluteString
            let image = all.first { ($0.attribute("rel") ?? "").contains("/image") }
            return RemoteEntry(id: id, title: title, path: target.absoluteString,
                               kind: acquire == nil ? .directory : mediaKind(target, mime: acquire?.attribute("type")),
                               cover: link(image?.attribute("href"), base: base), acquisition: acquire == nil ? nil : target,
                               author: node.children.first { $0.name == "author" }?.text)
        }
        return RemotePage(entries: values, next: link(links(root).first { $0.attribute("rel") == "next" }?.attribute("href"), base: base),
                          search: link(links(root).first { $0.attribute("rel") == "search" }?.attribute("href"), base: base),
                          searchDescription: links(root).first { $0.attribute("rel") == "search" }?.attribute("type")?.contains("opensearchdescription") == true)
    }
    private static func json(_ data: Data, base: URL) throws -> RemotePage {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NetworkFailure.malformed }
        func links(_ item: [String: Any]) -> [[String: Any]] { item["links"] as? [[String: Any]] ?? [] }
        func rel(_ item: [String: Any], _ name: String) -> Bool {
            (item["rel"] as? String)?.contains(name) == true || (item["rel"] as? [String])?.contains(where: { $0.contains(name) }) == true
        }
        var entries: [RemoteEntry] = []
        let navigation = (root["navigation"] as? [[String: Any]] ?? []) + (root["groups"] as? [[String: Any]] ?? []).flatMap { $0["navigation"] as? [[String: Any]] ?? [] }
        for item in navigation {
            if let target = link(item["href"] as? String, base: base) {
                entries.append(RemoteEntry(id: target.absoluteString, title: item["title"] as? String ?? "", path: target.absoluteString, kind: .directory))
            }
        }
        let publications = (root["publications"] as? [[String: Any]] ?? []) + (root["groups"] as? [[String: Any]] ?? []).flatMap { $0["publications"] as? [[String: Any]] ?? [] }
        for item in publications {
            let metadata = item["metadata"] as? [String: Any] ?? [:]
            guard let acquisition = links(item).first(where: { rel($0, "acquisition") }), let target = link(acquisition["href"] as? String, base: base) else { continue }
            let cover = (item["images"] as? [[String: Any]])?.first
            let authors = metadata["author"] as? [[String: Any]] ?? []
            entries.append(RemoteEntry(id: metadata["identifier"] as? String ?? target.absoluteString, title: metadata["title"] as? String ?? target.lastPathComponent,
                                       path: target.absoluteString, kind: mediaKind(target, mime: acquisition["type"] as? String), cover: link(cover?["href"] as? String, base: base),
                                       acquisition: target, author: authors.compactMap { $0["name"] as? String }.joined(separator: ", ")))
        }
        return RemotePage(entries: entries, next: link(links(root).first { rel($0, "next") }?["href"] as? String, base: base),
                          search: link(links(root).first { rel($0, "search") }?["href"] as? String, base: base))
    }
}
