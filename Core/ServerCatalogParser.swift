import Foundation

enum ServerCatalogParser {
    static func object(_ data: Data) throws -> [String: Any] {
        guard data.count <= SafeXML.maxBytes, let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NetworkFailure.malformed }
        return root
    }
    static func plex(_ data: Data) throws -> (id: String?, entries: [RemoteEntry]) {
        if data.first(where: { ![9,10,13,32].contains($0) }) == 60 {
            let root = try SafeXML.parse(data)
            let entries = root.children.filter { ["directory", "video", "track", "photo"].contains($0.name) }.compactMap { node -> RemoteEntry? in
                guard let key = node.attribute("key") else { return nil }
                let part = node.children.first(where: { $0.name == "media" })?.children.first(where: { $0.name == "part" })?.attribute("key")
                let photo = node.name == "photo"
                return RemoteEntry(id: node.attribute("ratingKey") ?? key, title: node.attribute("title") ?? "", path: photo ? (part ?? key) : key,
                                   kind: node.name == "directory" ? .directory : node.name == "track" ? .audio : photo ? (part == nil ? .file : .image) : .video,
                                   capabilities: photo && part == nil ? [] : .localReadOnly)
            }
            return (root.attribute("machineIdentifier"), entries)
        }
        let object = try self.object(data)
        let root = object["MediaContainer"] as? [String: Any] ?? object
        let items = (root["Directory"] as? [[String: Any]] ?? []).map { ($0, true) } + (root["Metadata"] as? [[String: Any]] ?? []).map { ($0, false) }
        let entries = items.compactMap { pair -> RemoteEntry? in
            let (item, libraryDirectory) = pair
            guard let key = item["key"] as? String else { return nil }
            let type = item["type"] as? String ?? ""
            let folder = libraryDirectory || !["movie", "episode", "track", "photo", "clip"].contains(type)
            let media = (item["Media"] as? [[String: Any]])?.first
            let part = (media?["Part"] as? [[String: Any]])?.first
            let path = folder ? key : part?["key"] as? String ?? key
            return RemoteEntry(id: item["ratingKey"] as? String ?? key, title: item["title"] as? String ?? "", path: path,
                               kind: folder ? .directory : type == "track" ? .audio : type == "photo" ? (part?["key"] as? String == nil ? .file : .image) : .video,
                               size: (part?["size"] as? NSNumber)?.int64Value ?? 0,
                               cover: (item["thumb"] as? String).flatMap(URL.init(string:)),
                               capabilities: type == "photo" && part?["key"] as? String == nil ? [] : .localReadOnly)
        }
        return (root["machineIdentifier"] as? String, entries)
    }
    static func fin(_ data: Data) throws -> [RemoteEntry] {
        let root = try object(data)
        guard let items = root["Items"] as? [[String: Any]] else { throw NetworkFailure.malformed }
        return items.compactMap { item in
            guard let id = item["Id"] as? String else { return nil }
            let type = item["Type"] as? String ?? ""
            let folder = item["IsFolder"] as? Bool == true || ["CollectionFolder", "Series", "Season", "MusicAlbum", "MusicArtist", "Playlist", "Folder", "BoxSet"].contains(type)
            return RemoteEntry(id: id, title: item["Name"] as? String ?? "", path: id, kind: folder ? .directory : type == "Audio" ? .audio : type == "Photo" ? .file : .video,
                               modified: ISO8601DateFormatter().date(from: item["DateCreated"] as? String ?? "") ?? .distantPast,
                               capabilities: type == "Photo" && !folder ? [] : .localReadOnly)
        }
    }
    static func subsonic(_ data: Data, category: String) throws -> [RemoteEntry] {
        let object = try self.object(data)
        guard let root = object["subsonic-response"] as? [String: Any], root["status"] as? String == "ok" else { throw NetworkFailure.authentication }
        let container: [String: Any]
        var values: [[String: Any]] = []
        switch category {
        case "artists":
            container = root["artists"] as? [String: Any] ?? [:]
            values = (container["index"] as? [[String: Any]] ?? []).flatMap { $0["artist"] as? [[String: Any]] ?? [] }
        case "artist": container = root["artist"] as? [String: Any] ?? [:]; values = container["album"] as? [[String: Any]] ?? []
        case "album": container = root["album"] as? [String: Any] ?? [:]; values = container["song"] as? [[String: Any]] ?? []
        case "playlists": container = root["playlists"] as? [String: Any] ?? [:]; values = container["playlist"] as? [[String: Any]] ?? []
        case "playlist": container = root["playlist"] as? [String: Any] ?? [:]; values = container["entry"] as? [[String: Any]] ?? []
        case "songs": container = root["randomSongs"] as? [String: Any] ?? [:]; values = container["song"] as? [[String: Any]] ?? []
        default: container = root["albumList2"] as? [String: Any] ?? [:]; values = container["album"] as? [[String: Any]] ?? []
        }
        let leaf = ["album", "playlist", "songs"].contains(category)
        return values.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let next = category == "artists" ? "artist" : category == "playlists" ? "playlist" : "album"
            return RemoteEntry(id: id, title: item["title"] as? String ?? item["name"] as? String ?? "", path: leaf ? id : next + ":" + id,
                               kind: leaf ? .audio : .directory, size: (item["size"] as? NSNumber)?.int64Value ?? 0, author: item["artist"] as? String,
                               coverReference: item["coverArt"] as? String)
        }
    }
}
