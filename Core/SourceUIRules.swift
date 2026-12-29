import Foundation

enum SourceAccessAction: String, CaseIterable {
    case smb, webDAV, catalog, openList, deviceMedia, deviceMusic, folderMedia, folderFiles, backup, theme
    var title: String {
        switch self {
        case .smb: return "network_add_smb"
        case .webDAV: return "webdav_add"
        case .catalog: return "catalog_add"
        case .openList: return "openlist_connect"
        case .deviceMedia: return "add_device_media"
        case .deviceMusic: return "add_device_music"
        case .folderMedia: return "source_access_folder_media"
        case .folderFiles: return "source_access_folder_files"
        case .backup: return "backup_import"
        case .theme: return "appearance"
        }
    }
    var summary: String? {
        switch self {
        case .deviceMedia: return "source_access_device_media_summary"
        case .deviceMusic: return "source_access_device_music_summary"
        case .folderMedia: return "source_access_folder_media_summary"
        case .folderFiles: return "source_access_folder_files_summary"
        default: return nil
        }
    }
    var icon: String {
        switch self {
        case .smb: return "Lan"
        case .webDAV: return "Cloud"
        case .catalog: return "OPDS"
        case .openList: return "OpenList"
        case .deviceMedia: return "PermMedia"
        case .deviceMusic: return "MusicNote"
        case .folderMedia: return "FolderOpen"
        case .folderFiles: return "Inventory2"
        case .backup: return "FileDownload"
        case .theme: return "Palette"
        }
    }
}
enum SourceUIRules {
    static let local: [SourceAccessAction] = [.deviceMedia, .deviceMusic, .folderMedia, .folderFiles]
    static func network(includeSMB: Bool) -> [SourceKind] {
        (includeSMB ? [.smb] : []) + [.opds, .plex, .jellyfin, .emby, .navidrome]
    }
    static func title(_ kind: SourceKind, editing: Bool) -> String {
        switch kind {
        case .smb: return editing ? "network_edit_smb" : "network_add_smb"
        case .webDAV: return editing ? "webdav_edit" : "webdav_add"
        case .opds: return editing ? "opds_edit" : "opds_add"
        default: return "network_kind_" + kind.rawValue
        }
    }
    static func smb(host: String, port: String, path: String, source: NetworkSource) throws -> NetworkSource {
        guard let number = Int(port), (1...65535).contains(number), !host.isEmpty else { throw NetworkFailure.invalidAddress }
        var parts = URLComponents(); parts.scheme = "smb"; parts.host = host; parts.port = number
        guard let address = parts.url?.absoluteString else { throw NetworkFailure.invalidAddress }
        let normalized = try ResourceLocation.normalized(path)
        let split = normalized.split(separator: "/", maxSplits: 1).map(String.init)
        var result = source; result.address = address; result.share = split.first ?? ""; result.subpath = split.count > 1 ? split[1] : ""
        if result.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.name = host }
        return try result.validated()
    }
}
