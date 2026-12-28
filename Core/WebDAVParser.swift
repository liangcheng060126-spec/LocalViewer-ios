import Foundation

enum WebDAVParser {
    static func parse(_ data: Data, base: URL, directory: String = "", capabilities: SourceCapabilities = .localReadOnly) throws -> [RemoteEntry] {
        let root = try SafeXML.parse(data)
        guard root.name == "multistatus" else { throw NetworkFailure.malformed }
        return try root.children.filter { $0.name == "response" }.compactMap { response in
            guard let href = response.children.first(where: { $0.name == "href" })?.text else { throw NetworkFailure.malformed }
            let path = try NetworkPolicy.relative(href, base: base)
            if path == directory { return nil }
            let components = path.split(separator: "/").map(String.init)
            guard components.dropLast().joined(separator: "/") == directory else { return nil }
            let valid = response.children.filter { node in node.name == "propstat" && node.children.contains { $0.name == "status" && $0.text.split(separator: " ").dropFirst().first == "200" } }
            let props = valid.flatMap { $0.children.filter { $0.name == "prop" } }.flatMap(\.children)
            guard !props.isEmpty else { return nil }
            func property(_ name: String) -> XMLNode? { props.first { $0.name == name } }
            let folder = property("resourcetype")?.children.contains { $0.name == "collection" } == true
            var granted = capabilities
            if let privileges = property("current-user-privilege-set") {
                let names = Set(privileges.descendants("privilege").flatMap { $0.children.map(\.name) })
                if names.intersection(["write", "all"]).isEmpty {
                    granted = .localReadOnly
                    if names.contains("bind"), capabilities.contains(.upload) { granted.insert(.upload) }
                    if names.contains("unbind"), capabilities.contains(.delete) { granted.insert(.delete) }
                    if names.contains("bind"), names.contains("unbind") { granted.formUnion(capabilities.intersection([.rename, .trash, .restore])) }
                }
            }
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            return RemoteEntry(id: path, title: property("displayname")?.text.nonEmpty ?? components.last ?? path,
                               path: path, kind: MediaKind.classify(path, directory: folder),
                               size: max(0, Int64(property("getcontentlength")?.text ?? "") ?? 0),
                               modified: formatter.date(from: property("getlastmodified")?.text ?? "") ?? .distantPast,
                               validator: property("getetag")?.text.nonEmpty, capabilities: granted)
        }
    }
}
extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
