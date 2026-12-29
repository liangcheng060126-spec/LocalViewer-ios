import Foundation
import CryptoKit

extension HTTPRemoteProvider {
    func musicIdentity() async throws -> String? {
        let anchor: String
        if let expected = source.serverID, expected.hasPrefix("subsonic-library:") {
            let parts = expected.split(separator: ":"); guard parts.count == 3, let data = Data(base64Encoded: String(parts[1])), let value = String(data: data, encoding: .utf8) else { throw NetworkFailure.identityMismatch }; anchor = value
        } else {
            let response = try await get(subsonicURL("getAlbumList2", extra: [URLQueryItem(name: "type", value: "alphabeticalByName"), URLQueryItem(name: "size", value: "1")]))
            let entries = try ServerCatalogParser.subsonic(response.data, category: "albums")
            guard let entry = entries.first else { return nil }; anchor = entry.id
        }
        let response = try await get(subsonicURL("getAlbum", id: anchor))
        let envelope = try ServerCatalogParser.object(response.data)["subsonic-response"] as? [String: Any]
        guard envelope?["status"] as? String == "ok", let album = envelope?["album"] as? [String: Any], album["id"] as? String == anchor else { throw NetworkFailure.identityMismatch }
        let encoded = try JSONSerialization.data(withJSONObject: [anchor, album["name"] as? String ?? "", album["artist"] as? String ?? ""])
        return "subsonic-library:" + Data(anchor.utf8).base64EncodedString() + ":" + SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined()
    }
    func plexList(_ path: String, query: String, sort: ServerSort) async throws -> RemotePage {
        let route: String
        if path.isEmpty {
            route = sort == .resume ? "hubs/home/continueWatching" : sort == .recent ? "library/recentlyAdded" : "library/sections"
        } else if path.hasPrefix("/") {
            route = String(path.dropFirst())
        } else { route = "library/sections/" + path + "/all" }
        var queryItems = [URLQueryItem(name: "X-Plex-Container-Size", value: "100")]
        let order = sort == .added ? "addedAt:desc" : sort == .recent ? "lastViewedAt:desc" : "titleSort:asc"
        queryItems.append(URLQueryItem(name: "sort", value: order))
        if !query.isEmpty { queryItems.append(URLQueryItem(name: "title", value: query)) }
        let target = try url(route, query: queryItems)
        let response = try await get(target, headers: ["Accept": "application/json"])
        var page = RemotePage(entries: try ServerCatalogParser.plex(response.data).entries)
        let root = try ServerCatalogParser.object(response.data)["MediaContainer"] as? [String: Any] ?? [:]
        let start = (root["offset"] as? NSNumber)?.intValue ?? 0
        let count = (root["size"] as? NSNumber)?.intValue ?? page.entries.count
        if let total = (root["totalSize"] as? NSNumber)?.intValue, start + count < total, count > 0 {
            var parts = URLComponents(url: target, resolvingAgainstBaseURL: false)
            parts?.queryItems = queryItems + [URLQueryItem(name: "X-Plex-Container-Start", value: String(start + count))]
            page.next = parts?.url
        }
        page.entries = page.entries.map { item in
            var item = item
            if item.isDirectory, Int(item.path) != nil { item.path = "/library/sections/" + item.path + "/all" }
            if let cover = item.cover { item.cover = URL(string: cover.relativeString, relativeTo: try? source.baseURL)?.absoluteURL }
            return item
        }
        return page
    }
    func finList(_ path: String, query: String, sort: ServerSort) async throws -> RemotePage {
        guard let userID = source.userID, !userID.isEmpty else { throw NetworkFailure.authentication }
        var items = [URLQueryItem(name: "Limit", value: "100"), URLQueryItem(name: "Fields", value: "MediaSources,DateCreated"),
                     URLQueryItem(name: "SortOrder", value: sort == .name ? "Ascending" : "Descending"),
                     URLQueryItem(name: "SortBy", value: sort == .added ? "DateCreated" : sort == .recent ? "DatePlayed" : "SortName")]
        let route: String
        if path.isEmpty, query.isEmpty, sort == .name { route = "Users/" + userID + "/Views" }
        else if sort == .resume, path.isEmpty { route = "Users/" + userID + "/Items/Resume" }
        else {
            route = "Users/" + userID + "/Items"
            if !path.isEmpty { items.append(URLQueryItem(name: "ParentId", value: path)) }
            if !query.isEmpty { items += [URLQueryItem(name: "SearchTerm", value: query), URLQueryItem(name: "Recursive", value: "true")] }
            if sort == .recent { items.append(URLQueryItem(name: "Filters", value: "IsPlayed")) }
        }
        let target = try url(route, query: items); let response = try await get(target)
        var page = RemotePage(entries: try ServerCatalogParser.fin(response.data))
        let root = try ServerCatalogParser.object(response.data)
        if let count = root["TotalRecordCount"] as? Int, count > page.entries.count, !page.entries.isEmpty {
            var parts = URLComponents(url: target, resolvingAgainstBaseURL: false)
            parts?.queryItems = items + [URLQueryItem(name: "StartIndex", value: String(page.entries.count))]; page.next = parts?.url
        }
        page.entries = try page.entries.map { entry in
            var entry = entry; entry.cover = try url("Items/" + entry.id + "/Images/Primary", query: [URLQueryItem(name: "maxWidth", value: "240")]); return entry
        }
        return page
    }
    func subsonicURL(_ method: String, id: String? = nil, extra: [URLQueryItem] = []) throws -> URL {
        guard !credentials.username.isEmpty, !credentials.password.isEmpty else { throw NetworkFailure.authentication }
        let salt = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let token = Insecure.MD5.hash(data: Data((credentials.password + salt).utf8)).map { String(format: "%02x", $0) }.joined()
        var query = [URLQueryItem(name: "u", value: credentials.username), URLQueryItem(name: "t", value: token), URLQueryItem(name: "s", value: salt),
                     URLQueryItem(name: "v", value: "1.16.1"), URLQueryItem(name: "c", value: "LocalViewer"), URLQueryItem(name: "f", value: "json")]
        if let id = id { query.append(URLQueryItem(name: "id", value: id)) }; query += extra
        return try url("rest/" + method + ".view", query: query)
    }
    func musicList(_ path: String) async throws -> RemotePage {
        if path.isEmpty {
            return RemotePage(entries: [RemoteEntry(id: "artists", title: NSLocalizedString("music_artists", comment: ""), path: "artists", kind: .directory),
                                        RemoteEntry(id: "albums", title: NSLocalizedString("music_albums", comment: ""), path: "albums", kind: .directory),
                                        RemoteEntry(id: "songs", title: NSLocalizedString("music_songs", comment: ""), path: "songs", kind: .directory),
                                        RemoteEntry(id: "playlists", title: NSLocalizedString("music_playlists", comment: ""), path: "playlists", kind: .directory)])
        }
        let parts = path.split(separator: ":", maxSplits: 1).map(String.init)
        let category = parts[0]; let id = parts.count > 1 ? parts[1] : nil
        let methods = ["artists": "getArtists", "artist": "getArtist", "albums": "getAlbumList2", "album": "getAlbum", "songs": "getRandomSongs", "playlists": "getPlaylists", "playlist": "getPlaylist"]
        guard let method = methods[category] else { throw NetworkFailure.invalidAddress }
        let target = try subsonicURL(method, id: id, extra: category == "albums" ? [URLQueryItem(name: "type", value: "newest"), URLQueryItem(name: "size", value: "100")] : [])
        let response = try await get(target)
        var entries = try ServerCatalogParser.subsonic(response.data, category: category)
        entries = try entries.map { entry in var entry = entry; entry.cover = try subsonicURL("getCoverArt", id: entry.coverReference ?? entry.id, extra: [URLQueryItem(name: "size", value: "240")]); return entry }
        return RemotePage(entries: entries)
    }
    func nextPage(_ target: URL) async throws -> RemotePage {
        let base = try source.baseURL
        if source.kind == .opds { let response = try await get(target); return try OPDSParser.parse(response.data, base: response.response.url ?? target) }
        guard NetworkPolicy.authenticationScope(target, base: base) else { throw NetworkFailure.invalidAddress }
        let response = try await get(target, headers: ["Accept": "application/json"])
        let root = try ServerCatalogParser.object(response.data)
        var parts = URLComponents(url: target, resolvingAgainstBaseURL: false)
        let plex = source.kind == .plex
        let container = plex ? root["MediaContainer"] as? [String: Any] ?? [:] : root
        let entries = plex ? try ServerCatalogParser.plex(response.data).entries : try ServerCatalogParser.fin(response.data)
        let field = plex ? "X-Plex-Container-Start" : "StartIndex"
        let start = parts?.queryItems?.first { $0.name == field }?.value.flatMap(Int.init) ?? 0
        let total = (container[plex ? "totalSize" : "TotalRecordCount"] as? NSNumber)?.intValue ?? 0
        var next: URL?
        if !entries.isEmpty, start + entries.count < total {
            let existing = parts?.queryItems ?? []
            parts?.queryItems = existing.filter { $0.name != field } + [URLQueryItem(name: field, value: String(start + entries.count))]; next = parts?.url
        }
        return RemotePage(entries: entries, next: next)
    }
}

enum ServerLogin {
    static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? DiagnosticReport(channel: .local, device: .other, systemMajor: 0, systemMinor: 0, physical: false, statuses: [:]).appVersion }
    static func fin(source: NetworkSource, credentials: SourceCredentials) async throws -> (token: String, userID: String, serverID: String) {
        let transport = HTTPTransport(source: source, credentials: SourceCredentials())
        let url = try NetworkPolicy.child("Users/AuthenticateByName", base: source.baseURL)
        let body = try JSONSerialization.data(withJSONObject: ["Username": credentials.username, "Pw": credentials.password])
        let auth = "MediaBrowser Client=\"LocalViewer\", Device=\"iOS\", DeviceId=\"" + source.id.uuidString + "\", Version=\"" + appVersion + "\""
        let response = try await transport.send(transport.request(url, method: "POST", headers: ["Content-Type": "application/json", "X-Emby-Authorization": auth], body: body))
        let root = try ServerCatalogParser.object(response.data)
        guard let token = root["AccessToken"] as? String, let user = root["User"] as? [String: Any], let userID = user["Id"] as? String,
              let serverID = root["ServerId"] as? String, !token.isEmpty else { throw NetworkFailure.authentication }
        if let expected = source.serverID, expected != serverID { throw NetworkFailure.identityMismatch }
        return (token, userID, serverID)
    }
    struct PlexPIN { let id: Int; let code: String; let expires: Date }
    struct PlexServer: Identifiable { let id: String; let name: String; let address: String; let token: String }
    static func plexRequest(_ path: String, token: String = "", id: UUID, method: String = "GET") async throws -> HTTPResponse {
        var config = NetworkSource(); config.kind = .opds; config.address = "https://plex.tv"
        let transport = HTTPTransport(source: config, credentials: SourceCredentials())
        let target = try NetworkPolicy.child(path, base: config.baseURL)
        var headers = ["Accept": "application/json", "X-Plex-Product": "LocalViewer", "X-Plex-Version": appVersion, "X-Plex-Client-Identifier": id.uuidString]
        if !token.isEmpty { headers["X-Plex-Token"] = token }
        return try await transport.send(transport.request(target, method: method, headers: headers))
    }
    static func plexPIN(id: UUID) async throws -> PlexPIN {
        let response = try await plexRequest("api/v2/pins", id: id, method: "POST")
        let root = try ServerCatalogParser.object(response.data)
        guard let pin = root["id"] as? Int, let code = root["code"] as? String else { throw NetworkFailure.malformed }
        return PlexPIN(id: pin, code: code, expires: Date().addingTimeInterval(600))
    }
    static func plexToken(pin: PlexPIN, id: UUID) async throws -> String {
        guard pin.expires > Date() else { throw NetworkFailure.authentication }
        let response = try await plexRequest("api/v2/pins/" + String(pin.id), id: id)
        guard let token = try ServerCatalogParser.object(response.data)["authToken"] as? String, !token.isEmpty else { throw NetworkFailure.approvalRequired }; return token
    }
    static func plexServers(token: String, id: UUID) async throws -> [PlexServer] {
        let response = try await plexRequest("api/v2/resources", token: token, id: id)
        guard let devices = try JSONSerialization.jsonObject(with: response.data) as? [[String: Any]] else { throw NetworkFailure.malformed }
        return devices.filter { ($0["provides"] as? String)?.contains("server") == true }.flatMap { server -> [PlexServer] in
            guard let machine = server["clientIdentifier"] as? String else { return [] }
            return (server["connections"] as? [[String: Any]] ?? []).compactMap { connection in
                guard let uri = connection["uri"] as? String else { return nil }
                return PlexServer(id: machine + "|" + uri, name: server["name"] as? String ?? "Plex", address: uri, token: server["accessToken"] as? String ?? token)
            }
        }
    }
}
