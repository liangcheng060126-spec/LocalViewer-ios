import Foundation
import AVFoundation
import UIKit
import ImageIO
import CryptoKit
import Combine

@MainActor final class MusicArtwork: ObservableObject {
    @Published private(set) var tags: [ResourceID: MusicTags] = [:]
    private let root: URL?
    private var scanning = false
    private var persistence: PlaybackTagPersistence?
    private var authorization: HistoryAuthorization?
    init() {
        root = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("PlaybackArtwork", isDirectory: true)
        if let root = root { try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            if let data = try? Data(contentsOf: root.appendingPathComponent("tags.json")), data.count <= 16 * 1024 * 1024 { tags = (try? JSONDecoder().decode([ResourceID: MusicTags].self, from: data)) ?? [:] }
        }
    }
    func connect(_ authorization: HistoryAuthorization) {
        self.authorization = authorization
        if let root = root { persistence = PlaybackTagPersistence(root: root, authorization: authorization) }
    }
    func load(_ entry: PlaybackEntry, resource: PlaybackResource, into session: MediaSession, workspace: NetworkWorkspace?, allowServer: Bool) async {
        let generation = authorization?.generation ?? -1
        var result = await probe(resource.asset(), fallback: entry.tags)
        if let vlc = session.engine as? VLCKitEngine {
            let snapshot = vlc.metadataSnapshot()
            if entry.tags.track == 0, !snapshot.0.title.isEmpty { result.0.title = snapshot.0.title }
            if result.0.artist.isEmpty { result.0.artist = snapshot.0.artist }
            if result.0.album.isEmpty { result.0.album = snapshot.0.album }
            if result.1 == nil { result.1 = snapshot.1 }
        }
        guard resource.valid(), !Task.isCancelled else { return }
        tags[entry.item.id] = result.0
        try? persistence?.record(result.0, item: entry.item, generation: generation)
        var artwork = result.1
        if artwork == nil, resource.url.isFileURL { artwork = localCover(resource.url, lease: resource.lease) }
        if artwork == nil, allowServer, let workspace = workspace { artwork = await workspace.playbackArtwork(entry.item.id) }
        if authorization?.permits(entry.item, generation: generation) == true, PrivacyAuthorization.shared.policy.coverCache, let artwork = artwork, let path = cacheURL(entry.item.id), let data = artwork.jpegData(compressionQuality: 0.85) { try? data.write(to: path, options: .atomic) }
        guard session.current?.id == entry.id, !Task.isCancelled else { return }
        session.tags = result.0; session.artwork = artwork; session.didChange?()
    }
    func scan(_ model: AppModel) async {
        guard !scanning else { return }; scanning = true; defer { scanning = false }
        for item in model.media.filter({ $0.kind == .audio && !$0.trashed && !$0.hidden && [.files, .imported].contains($0.sourceKind) }) {
            let generation = authorization?.generation ?? -1
            if Task.isCancelled { return }
            if tags[item.id] != nil { continue }
            guard let (url, lease) = try? await model.resolve(item) else { continue }
            let result = await probe(AVURLAsset(url: url), fallback: MusicTags(title: item.title))
            withExtendedLifetime(lease) {}
            tags[item.id] = result.0
            try? persistence?.record(result.0, item: item, generation: generation)
        }
    }
    private func probe(_ asset: AVAsset, fallback: MusicTags) async -> (MusicTags, UIImage?) {
        var tags = fallback; var artwork: UIImage?
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                switch item.commonKey {
                case .commonKeyTitle: if fallback.track == 0, let title = try? await item.load(.stringValue), !title.isEmpty { tags.title = title }
                case .commonKeyArtist: if tags.artist.isEmpty { tags.artist = (try? await item.load(.stringValue)) ?? "" }
                case .commonKeyAlbumName: if tags.album.isEmpty { tags.album = (try? await item.load(.stringValue)) ?? "" }
                case .commonKeyArtwork: if let data = try? await item.load(.dataValue), data.count <= 4 * 1024 * 1024 { artwork = Self.decode(data) }
                default: break
                }
            }
        }
        return (tags, artwork)
    }
    private func localCover(_ url: URL, lease: FilesLease?) -> UIImage? {
        for name in [url.deletingPathExtension().lastPathComponent + ".jpg", url.deletingPathExtension().lastPathComponent + ".png", "cover.jpg", "folder.jpg", "cover.png"] {
            let candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            if let lease = lease {
                let base = lease.root.standardizedFileURL.path
                guard candidate.standardizedFileURL.path.hasPrefix(base + "/"), (try? lease.resolve(String(candidate.path.dropFirst(base.count + 1)))) != nil else { continue }
            }
            guard let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]), values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? Int.max) <= 4 * 1024 * 1024,
                  let data = try? Data(contentsOf: candidate), let image = Self.decode(data) else { continue }
            return image
        }
        return nil
    }
    static func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 512, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
    func cached(_ id: ResourceID) -> UIImage? { guard PrivacyAuthorization.shared.policy.coverCache else { return nil }; return cacheURL(id).flatMap { UIImage(contentsOfFile: $0.path) } }
    private func cacheURL(_ id: ResourceID) -> URL? {
        let digest = SHA256.hash(data: Data((id.sourceID.uuidString + ":" + id.objectID).utf8)).map { String(format: "%02x", $0) }.joined()
        return root?.appendingPathComponent(digest + ".jpg")
    }
}
