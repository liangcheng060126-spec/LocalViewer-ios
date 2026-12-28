import Foundation

// Catalog acquisition URLs can contain signed parameters. The entire descriptor is stored in
// a per-source Keychain item; no transfer JSON, token-bearing URL or resume blob is written to disk.
struct SecureTransferRecord: Codable {
    let id: UUID
    let sourceID: UUID
    let revision: Int
    let entryID: String
    let title: String
    let path: String
    let kind: MediaKind
    let size: Int64
    let modified: Date
    let validator: String?
    let acquisition: URL?
    let direction: String
    let localPath: String?
    let state: TransferState
    let openWhenComplete: Bool
    let bookID: UUID?
    init(_ job: TransferJob, root: URL) {
        id = job.id; sourceID = job.sourceID; revision = job.revision; entryID = job.entry.id
        title = job.entry.title; path = job.entry.path; kind = job.entry.kind; size = job.entry.size
        modified = job.entry.modified; validator = job.entry.validator; acquisition = job.entry.acquisition
        direction = job.direction.rawValue; state = job.state; openWhenComplete = job.openWhenComplete; bookID = job.book?.id
        if let file = job.local, file.path.hasPrefix(root.path + "/") { localPath = String(file.path.dropFirst(root.path.count + 1)) }
        else { localPath = nil }
    }
    func restore(source: NetworkSource, root: URL, books: [Book]) throws -> TransferJob {
        guard sourceID == source.id, revision == source.revision, entryID.utf8.count <= 16_384, path.utf8.count <= 16_384,
              let direction = TransferDirection(rawValue: direction) else { throw NetworkFailure.changed }
        let local: URL?
        if let relative = localPath { local = root.appendingPathComponent(try ResourceLocation.normalized(relative)) } else { local = nil }
        var job = TransferJob(sourceID: sourceID, revision: revision,
                              entry: RemoteEntry(id: entryID, title: title, path: path, kind: kind, size: size, modified: modified, validator: validator, acquisition: acquisition),
                              direction: direction, local: local, state: TransferRules.restoredState(state), openWhenComplete: false)
        job.id = id; job.book = books.first { $0.id == bookID }
        return job
    }
}
