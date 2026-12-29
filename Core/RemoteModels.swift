import Foundation

struct RemoteEntry: Identifiable, Equatable {
    var id: String
    var title: String
    var path: String
    var kind: MediaKind
    var size: Int64 = 0
    var modified: Date = .distantPast
    var validator: String?
    var cover: URL?
    var acquisition: URL?
    var author: String?
    var coverReference: String?
    var capabilities: SourceCapabilities = .localReadOnly
    var isDirectory: Bool { kind == .directory }
    var imageFilename: String {
        if let acquisition = acquisition, !acquisition.lastPathComponent.isEmpty { return acquisition.lastPathComponent }
        let relative = path.components(separatedBy: "?")[0]
        let leaf = (relative as NSString).lastPathComponent
        return leaf.isEmpty ? title : leaf
    }
    var suggestedFilename: String {
        let name = TransferRules.safeFilename(title, fallback: "download")
        if MediaKind.classify(name) != .file { return name }
        let extensions: [MediaKind: String] = [.archive: "cbz", .image: "jpg", .pdf: "pdf", .text: "txt", .epub: "epub", .ebook: "html", .audio: "mp3", .video: "mp4"]
        return extensions[kind].map { name + "." + $0 } ?? name
    }
}
struct RemotePage {
    var entries: [RemoteEntry]
    var next: URL?
    var search: URL?
    var searchDescription = false
}
struct ResourceStat {
    let size: Int64
    let validator: String?
    let capabilities: SourceCapabilities
}
// Transient only. Never Codable: URLs and headers can contain short-lived authentication material.
struct MediaResource {
    let id: ResourceID
    let kind: MediaKind
    let playback: PlaybackSource
}
struct PlaybackSource {
    let url: URL
    let headers: [String: String]
    let sourceID: UUID
    let revision: Int
}

enum RemoteCapabilities {
    static func granted(source: NetworkSource, serverWrites: Bool, trash: Bool = false) -> SourceCapabilities {
        var result = SourceCapabilities.localReadOnly
        if !source.catalogReadOnly, source.allowWrites, serverWrites {
            result.formUnion([.upload, .rename, .delete])
            if trash { result.formUnion([.trash, .restore]) }
        }
        return result
    }
}
