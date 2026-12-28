import Foundation
import CryptoKit

actor RemoteCache {
    static let fileLimit: Int64 = 1024 * 1024 * 1024
    static let totalLimit: Int64 = 2 * 1024 * 1024 * 1024
    struct Metadata: Codable { let size: Int64; let validator: String? }
    private var pinned = Set<URL>()
    private var reservations: [URL: Int64] = [:]
    private let root: URL
    init(root: URL) { self.root = root.appendingPathComponent("RemoteCache", isDirectory: true) }
    static func key(_ value: String) -> String { SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined() }
    func prepare(source: NetworkSource, entry: RemoteEntry, stat: ResourceStat) throws -> URL {
        guard stat.size <= Self.fileLimit else { throw NetworkFailure.tooLarge }
        let parent = root.appendingPathComponent(source.id.uuidString).appendingPathComponent(String(source.revision)).appendingPathComponent(Self.key(entry.id))
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let name = entry.suggestedFilename
        let file = parent.appendingPathComponent(name); let metadata = parent.appendingPathComponent(".validator.json")
        let previous = try? JSONDecoder().decode(Metadata.self, from: Data(contentsOf: metadata))
        if previous?.size != stat.size || previous?.validator != stat.validator || stat.validator == nil {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
        try LibraryJournal.write(Metadata(size: stat.size, validator: stat.validator), to: metadata)
        if !FileManager.default.fileExists(atPath: file.path) { guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw NetworkFailure.permission } }
        pinned.insert(parent)
        reservations[parent] = stat.size > 0 ? stat.size : Self.fileLimit
        do { try evict() }
        catch { pinned.remove(parent); reservations[parent] = nil; throw error }
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return file
    }
    func size(_ file: URL) -> Int64 { Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    func release(_ file: URL) { pinned.remove(file.deletingLastPathComponent()); reservations[file.deletingLastPathComponent()] = nil }
    func discard(_ file: URL) throws {
        pinned.remove(file.deletingLastPathComponent())
        reservations[file.deletingLastPathComponent()] = nil
        if FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) { try FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    }
    func removeSource(_ id: UUID) throws {
        let target = root.appendingPathComponent(id.uuidString)
        guard !pinned.contains(where: { $0.path.hasPrefix(target.path + "/") }) else { throw NetworkFailure.conflict }
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
    }
    private func evict() throws {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return }
        var total: Int64 = 0; var candidates: [(URL, Int64, Date)] = []; var activeBytes: [URL: Int64] = [:]
        for case let file as URL in files {
            let value = try file.resourceValues(forKeys: Set(keys)); guard value.isRegularFile == true else { continue }
            let bytes = Int64(value.fileSize ?? 0); total += bytes
            if pinned.contains(file.deletingLastPathComponent()) { activeBytes[file.deletingLastPathComponent(), default: 0] += bytes }
            if !pinned.contains(file.deletingLastPathComponent()) { candidates.append((file, bytes, value.contentModificationDate ?? .distantPast)) }
        }
        let reserved = reservations.reduce(Int64(0)) { $0 + max(0, $1.value - activeBytes[$1.key, default: 0]) }
        for (file, bytes, _) in candidates.sorted(by: { $0.2 < $1.2 }) where total + reserved > Self.totalLimit {
            try FileManager.default.removeItem(at: file); total -= bytes
        }
        guard total + reserved <= Self.totalLimit else { throw NetworkFailure.tooLarge }
    }
}
