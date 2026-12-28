import Foundation

struct RemoteTrashRecord: Codable, Identifiable {
    let id: UUID
    let sourceID: UUID
    let revision: Int
    let name: String
    let original: String
    let trashed: String
    var moved: Bool
}
@MainActor enum RemoteTrash {
    private static func file(_ id: UUID) throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("dav-trash-" + id.uuidString + ".json")
    }
    static func records(_ id: UUID) throws -> [RemoteTrashRecord] {
        let url = try file(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url); guard data.count <= 4 * 1024 * 1024 else { throw NetworkFailure.tooLarge }
        let records = try JSONDecoder().decode([RemoteTrashRecord].self, from: data)
        for record in records { guard record.sourceID == id else { throw NetworkFailure.malformed }; _ = try ResourceLocation.normalized(record.original); _ = try ResourceLocation.normalized(record.trashed) }
        return records
    }
    static func trash(_ entry: RemoteEntry, workspace: NetworkWorkspace, sourceID: UUID) async throws {
        guard let source = workspace.sources.first(where: { $0.id == sourceID }), source.kind == .webDAV else { throw NetworkFailure.readOnly }
        try source.require(.trash, granted: entry.capabilities)
        guard entry.path != ".localviewer-trash", !entry.path.hasPrefix(".localviewer-trash/") else { throw NetworkFailure.conflict }
        let provider = try workspace.provider(sourceID)
        do { try await provider.mkdir(".localviewer-trash") }
        catch NetworkFailure.conflict { /* Existing folder is checked through PROPFIND below. */ }
        catch NetworkFailure.server {
            // WebDAV 405 commonly means MKCOL already exists; verify before continuing.
            _ = try await provider.list(".localviewer-trash", query: "", sort: .name)
        }
        let id = UUID(); let destination = ".localviewer-trash/" + id.uuidString + "-" + TransferRules.safeFilename(entry.title, fallback: "item")
        var record = RemoteTrashRecord(id: id, sourceID: sourceID, revision: source.revision, name: entry.title, original: entry.path, trashed: destination, moved: false)
        var values = try records(sourceID); values.append(record); try LibraryJournal.write(values, to: file(sourceID))
        // Durable intent survives an ambiguous MOVE outcome; restoration probes the original and target, never resends blindly.
        try await provider.move(entry, destination: destination)
        record.moved = true; values.removeAll { $0.id == id }; values.append(record); try LibraryJournal.write(values, to: file(sourceID))
    }
    static func restore(_ record: RemoteTrashRecord, workspace: NetworkWorkspace) async throws {
        guard let source = workspace.sources.first(where: { $0.id == record.sourceID }), source.revision == record.revision, source.kind == .webDAV else { throw NetworkFailure.changed }
        let provider = try workspace.provider(record.sourceID)
        let entries = try await provider.list(".localviewer-trash", query: "", sort: .name).entries
        guard let entry = entries.first(where: { $0.path == record.trashed }) else {
            let parent = record.original.split(separator: "/").dropLast().joined(separator: "/")
            let originals = try await provider.list(parent, query: "", sort: .name).entries
            guard !record.moved, originals.contains(where: { $0.path == record.original }) else { throw NetworkFailure.notFound }
            try LibraryJournal.write(records(record.sourceID).filter { $0.id != record.id }, to: file(record.sourceID)); return
        }
        try source.require(.restore, granted: entry.capabilities)
        try await provider.move(entry, destination: record.original)
        let values = try records(record.sourceID).filter { $0.id != record.id }; try LibraryJournal.write(values, to: file(record.sourceID))
    }
    static func delete(_ record: RemoteTrashRecord, workspace: NetworkWorkspace) async throws {
        guard let source = workspace.sources.first(where: { $0.id == record.sourceID }), source.revision == record.revision, source.kind == .webDAV else { throw NetworkFailure.changed }
        let provider = try workspace.provider(record.sourceID)
        guard let entry = try await provider.list(".localviewer-trash", query: "", sort: .name).entries.first(where: { $0.path == record.trashed }) else { throw NetworkFailure.notFound }
        try source.require(.delete, granted: entry.capabilities); try await provider.delete(entry)
        try LibraryJournal.write(records(record.sourceID).filter { $0.id != record.id }, to: file(record.sourceID))
    }
}
