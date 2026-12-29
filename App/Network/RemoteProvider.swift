import Foundation

enum ServerSort: String, CaseIterable { case name, added, recent, resume }
protocol RemoteProvider: Actor {
    var source: NetworkSource { get }
    func test() async throws -> String?
    func list(_ path: String, query: String, sort: ServerSort) async throws -> RemotePage
    func stat(_ entry: RemoteEntry) async throws -> ResourceStat
    func imageBytes(_ entry: RemoteEntry, limit: Int) async throws -> Data
    func artworkBytes(_ entry: RemoteEntry, limit: Int) async throws -> Data
    func read(_ entry: RemoteEntry, range: Range<Int64>, validator: String?) async throws -> Data
    func stream(_ entry: RemoteEntry) async throws -> MediaResource
    func download(_ entry: RemoteEntry, to: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws
    func upload(_ local: URL, path: String, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws
    func mkdir(_ path: String) async throws
    func move(_ entry: RemoteEntry, destination: String) async throws
    func delete(_ entry: RemoteEntry) async throws
    func close() async
}

actor HTTPRemoteProvider: RemoteProvider {
    let source: NetworkSource
    let transport: HTTPTransport
    let credentials: SourceCredentials
    var writes = false
    var closed = false
    init(source: NetworkSource, credentials: SourceCredentials) {
        self.source = source; self.credentials = credentials; transport = HTTPTransport(source: source, credentials: credentials)
    }
    func close() { closed = true }
    func check() throws { guard !closed else { throw NetworkFailure.cancelled }; try Task.checkCancellation() }
    func url(_ path: String = "", query: [URLQueryItem] = []) throws -> URL {
        let target = try NetworkPolicy.child(path, base: source.baseURL)
        guard var parts = URLComponents(url: target, resolvingAgainstBaseURL: false) else { throw NetworkFailure.invalidAddress }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw NetworkFailure.invalidAddress }; return url
    }
    private func davDirURL(_ path: String = "") throws -> URL {
        let target = try url(path)
        guard var parts = URLComponents(url: target, resolvingAgainstBaseURL: false) else { throw NetworkFailure.invalidAddress }
        if !parts.percentEncodedPath.hasSuffix("/") {
            parts.percentEncodedPath += "/"
            source.recordDiagnostic(.list, phase: .validate, outcome: .ok, detailCode: .trailingSlashAdded)
        }
        guard let resolved = parts.url else { throw NetworkFailure.invalidAddress }
        return resolved
    }
    func get(_ url: URL, headers: [String: String] = [:]) async throws -> HTTPResponse {
        try check(); return try await transport.send(transport.request(url, headers: headers))
    }
    func capabilities() -> SourceCapabilities { RemoteCapabilities.granted(source: source, serverWrites: writes, trash: source.kind == .webDAV) }
    func test() async throws -> String? {
        do {
            let result = try await testImpl()
            source.recordDiagnostic(.testConnection, phase: .complete, outcome: .ok)
            return result
        } catch {
            source.recordDiagnostic(.testConnection, failure: DiagnosticError.classify(error))
            throw error
        }
    }
    private func testImpl() async throws -> String? {
        try check()
        switch source.kind {
        case .webDAV:
            // OPTIONS is advisory: servers such as AList/OpenList may reject or omit Allow on /dav.
            let rootDir = try davDirURL("")
            if let response = try? await transport.send(transport.request(rootDir, method: "OPTIONS")),
               let header = response.response.value(forHTTPHeaderField: "Allow"), !header.isEmpty {
                let allowed = Set(header.uppercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
                writes = allowed.isSuperset(of: ["PUT", "MKCOL", "MOVE", "DELETE"])
            } else {
                writes = source.allowWrites
                source.recordDiagnostic(.options, phase: .response, outcome: .fallback, detailCode: .optionsSkipped)
            }
            _ = try await davList("", preserveHTTPStatus: true); return nil
        case .opds: _ = try await list("", query: "", sort: .name); return nil
        case .plex:
            let response = try await get(url("identity"), headers: ["Accept": "application/json"])
            guard let id = try decodeCatalog({ try ServerCatalogParser.plex(response.data).id }), !id.isEmpty else { throw NetworkFailure.identityMismatch }
            if let expected = source.serverID, expected != id { throw NetworkFailure.identityMismatch }
            _ = try await get(url("library/sections"), headers: ["Accept": "application/json"]); return id
        case .emby, .jellyfin:
            let response = try await get(url("System/Info"))
            guard let id = try decodeCatalog({ try ServerCatalogParser.object(response.data)["Id"] as? String }) else { throw NetworkFailure.identityMismatch }
            if let expected = source.serverID, expected != id { throw NetworkFailure.identityMismatch }; return id
        case .navidrome:
            let response = try await get(subsonicURL("ping"))
            let root = try decodeCatalog { try ServerCatalogParser.object(response.data)["subsonic-response"] as? [String: Any] }
            guard root?["status"] as? String == "ok" else { throw NetworkFailure.authentication }
            let identity = try await musicIdentity()
            if let expected = source.serverID, expected != identity { throw NetworkFailure.identityMismatch }
            return identity
        default: throw NetworkFailure.malformed
        }
    }
    func list(_ path: String, query: String, sort: ServerSort) async throws -> RemotePage {
        do {
            let result = try await listImpl(path, query: query, sort: sort)
            source.recordDiagnostic(.list, phase: .parse, outcome: .ok, detailCode: .listing(result.entries.count))
            return result
        } catch {
            source.recordDiagnostic(.list, failure: DiagnosticError.classify(error), phase: .parse)
            throw error
        }
    }
    private func listImpl(_ path: String, query: String, sort: ServerSort) async throws -> RemotePage {
        try check()
        switch source.kind {
        case .webDAV: return RemotePage(entries: try await davList(path))
        case .opds:
            let target = path.isEmpty ? try source.baseURL : URL(string: path)
            guard var target = target else { throw NetworkFailure.invalidAddress }
            if !query.isEmpty {
                let first = try OPDSParser.parse(await get(target).data, base: target)
                guard var search = first.search else { throw NetworkFailure.notFound }
                if first.searchDescription { search = try OPDSParser.openSearch(await get(search).data, base: search) }
                target = try OPDSParser.searchURL(search, term: query)
            }
            let response = try await get(target); return try OPDSParser.parse(response.data, base: response.response.url ?? target)
        case .plex: return try await plexList(path, query: query, sort: sort)
        case .emby, .jellyfin: return try await finList(path, query: query, sort: sort)
        case .navidrome: return try await musicList(path)
        default: throw NetworkFailure.malformed
        }
    }
    func stat(_ entry: RemoteEntry) async throws -> ResourceStat {
        try check()
        let resource = try await stream(entry)
        let response: HTTPURLResponse
        do { response = try await transport.inspect(transport.request(resource.playback.url, method: "HEAD", headers: resource.playback.headers), preserveHTTPStatus: true) }
        catch let failure as MediaServerHttpError where failure.status == 405 || failure.status == 501 {
            // Some acquisition/CDN endpoints reject HEAD. Read only response headers, then cancel the body.
            var headers = resource.playback.headers; headers["Range"] = "bytes=0-0"
            response = try await transport.inspect(transport.request(resource.playback.url, headers: headers), preserveHTTPStatus: true)
        }
        let rangeTotal = response.statusCode == 206 ? response.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int64($0) } : nil
        return ResourceStat(size: rangeTotal ?? Int64(response.value(forHTTPHeaderField: "Content-Length") ?? "") ?? entry.size,
                            validator: response.value(forHTTPHeaderField: "ETag") ?? response.value(forHTTPHeaderField: "Last-Modified"), capabilities: capabilities())
    }
    func read(_ entry: RemoteEntry, range: Range<Int64>, validator: String?) async throws -> Data {
        let resource = try await stream(entry)
        var headers = resource.playback.headers; headers["Range"] = try HTTPRangeRules.header(range)
        if let validator = validator { headers["If-Range"] = validator }
        let response = try await transport.send(transport.request(resource.playback.url, headers: headers), limit: Int(range.count), preserveHTTPStatus: true)
        try HTTPRangeRules.validate(status: response.response.statusCode, contentRange: response.response.value(forHTTPHeaderField: "Content-Range"),
                                    requested: range, count: response.data.count, total: entry.size > 0 ? entry.size : nil,
                                    validator: response.validator, expected: validator)
        return response.data
    }
    func artworkBytes(_ entry: RemoteEntry, limit: Int) async throws -> Data {
        guard let cover = entry.cover else { return try await imageBytes(entry, limit: limit) }
        try check()
        let response = try await transport.send(transport.request(cover), limit: limit)
        try check()
        guard response.response.statusCode == 200 else { throw NetworkFailure.changed }
        try GalleryBudget.validate(count: response.data.count, expected: Int64(response.response.value(forHTTPHeaderField: "Content-Length") ?? ""), limit: limit)
        return response.data
    }
    func imageBytes(_ entry: RemoteEntry, limit: Int) async throws -> Data {
        try check()
        guard entry.size <= Int64(limit) else { throw NetworkFailure.tooLarge }
        let resource = try await stream(entry)
        let response = try await transport.send(transport.request(resource.playback.url, headers: resource.playback.headers), limit: limit)
        try check()
        guard response.response.statusCode == 200 else { throw NetworkFailure.changed }
        let expected = Int64(response.response.value(forHTTPHeaderField: "Content-Length") ?? "")
        try GalleryBudget.validate(count: response.data.count, expected: expected, limit: limit)
        if let expected = entry.validator {
            let etag = expected.hasPrefix("\"") || expected.hasPrefix("W/\"")
            let actual = response.response.value(forHTTPHeaderField: etag ? "ETag" : "Last-Modified")
            if let actual = actual { guard expected == actual else { throw NetworkFailure.changed } }
        }
        return response.data
    }
    func download(_ entry: RemoteEntry, to destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let resource = try await stream(entry)
        try await transport.download(transport.request(resource.playback.url, headers: resource.playback.headers), to: destination, limit: RemoteCache.fileLimit, progress: progress)
    }
    func stream(_ entry: RemoteEntry) async throws -> MediaResource {
        try check()
        let target: URL
        switch source.kind {
        case .webDAV: target = try url(entry.path)
        case .opds: guard let value = entry.acquisition ?? URL(string: entry.path) else { throw NetworkFailure.invalidAddress }; target = value
        case .plex:
            guard let value = URL(string: entry.path, relativeTo: try source.baseURL)?.absoluteURL,
                  NetworkPolicy.sameOrigin(value, try source.baseURL) else { throw NetworkFailure.invalidAddress }; target = value
        case .emby, .jellyfin:
            target = try url((entry.kind == .audio ? "Audio/" : "Videos/") + entry.id + "/stream", query: [URLQueryItem(name: "Static", value: "true")])
        case .navidrome: target = try subsonicURL("stream", id: entry.id)
        default: throw NetworkFailure.malformed
        }
        let request = try transport.request(target)
        return MediaResource(id: ResourceID(sourceID: source.id, objectID: entry.id), kind: entry.kind,
                             playback: PlaybackSource(url: target, headers: request.allHTTPHeaderFields ?? [:], sourceID: source.id, revision: source.revision))
    }
    func requireWrite(_ capability: SourceCapabilities) async throws {
        try check(); _ = try await test(); try source.require(capability, granted: capabilities())
    }
    func upload(_ local: URL, path: String, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        try await requireWrite(.upload)
        try source.require(.rename, granted: capabilities())
        let target = try url(path)
        do { _ = try await transport.inspect(transport.request(target, method: "HEAD")); throw NetworkFailure.conflict }
        catch NetworkFailure.notFound { /* Verified absent; final MOVE also uses Overwrite:F. */ }
        let operationID = UUID(uuidString: local.deletingLastPathComponent().lastPathComponent) ?? UUID()
        let stage = try url(TransferRules.uploadStagingPath(path, operationID: operationID))
        // Only this task's random staging object can be replaced on resume. The final name is create-only.
        let request = try transport.request(stage, method: "PUT", headers: ["Content-Type": "application/octet-stream"])
        try await transport.upload(request, file: local, progress: progress)
        try Task.checkCancellation()
        _ = try await transport.send(transport.request(stage, method: "MOVE", headers: ["Destination": target.absoluteString, "Overwrite": "F"]))
    }
    func mkdir(_ path: String) async throws {
        try await requireWrite(.upload); _ = try await transport.send(transport.request(davDirURL(path), method: "MKCOL"))
    }
    func move(_ entry: RemoteEntry, destination: String) async throws {
        try await requireWrite(.rename)
        try source.require(.rename, granted: entry.capabilities)
        _ = try await transport.send(transport.request(url(entry.path), method: "MOVE", headers: ["Destination": try url(destination).absoluteString, "Overwrite": "F"]))
    }
    func delete(_ entry: RemoteEntry) async throws {
        try await requireWrite(.delete)
        try source.require(.delete, granted: entry.capabilities)
        var headers: [String: String] = [:]; if let validator = entry.validator { headers["If-Match"] = validator }
        _ = try await transport.send(transport.request(url(entry.path), method: "DELETE", headers: headers))
    }
    private func davList(_ path: String, preserveHTTPStatus: Bool = false) async throws -> [RemoteEntry] {
        let body = Data("<?xml version=\"1.0\"?><d:propfind xmlns:d=\"DAV:\"><d:prop><d:displayname/><d:resourcetype/><d:getcontentlength/><d:getlastmodified/><d:getetag/><d:current-user-privilege-set/></d:prop></d:propfind>".utf8)
        let response = try await transport.send(transport.request(davDirURL(path), method: "PROPFIND", headers: ["Depth": "1", "Content-Type": "application/xml; charset=utf-8"], body: body), preserveHTTPStatus: preserveHTTPStatus)
        guard response.response.statusCode == 207 || (200..<300).contains(response.response.statusCode) else { throw NetworkFailure.malformed }
        do {
            let entries = try WebDAVParser.parse(response.data, base: source.baseURL, directory: path, capabilities: capabilities())
            source.recordDiagnostic(.propfind, phase: .parse, outcome: .ok, httpStatus: response.response.statusCode, detailCode: .listing(entries.count))
            return entries
        } catch {
            source.recordDiagnostic(.propfind, failure: DiagnosticError.classify(error), phase: .parse, detailCode: .xmlInvalid)
            throw error
        }
    }
    private func decodeCatalog<T>(_ decode: () throws -> T) rethrows -> T {
        do {
            let value = try decode()
            source.recordDiagnostic(.list, phase: .parse, outcome: .ok)
            return value
        } catch {
            source.recordDiagnostic(.list, failure: DiagnosticError.classify(error), phase: .parse, detailCode: .parseInvalid)
            throw error
        }
    }
}
