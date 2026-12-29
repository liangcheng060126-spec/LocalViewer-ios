import Foundation
import AMSMB2

private final class SMBOperationCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var active: Bool { lock.lock(); defer { lock.unlock() }; return !cancelled }
}

actor SMBProvider: RemoteProvider {
    let source: NetworkSource
    private let credentials: SourceCredentials
    private var connections: [String: Task<SMB2Manager, Error>] = [:]
    private var writable = Set<String>()
    private var closed = false
    init(source: NetworkSource, credentials: SourceCredentials) { self.source = source; self.credentials = credentials }
    private func manager() throws -> SMB2Manager {
        guard !closed else { throw NetworkFailure.cancelled }
        guard let manager = try SMB2Manager(url: source.baseURL, domain: source.domain,
                                           credential: URLCredential(user: credentials.username.isEmpty ? "guest" : credentials.username, password: credentials.password, persistence: .none)) else { throw NetworkFailure.invalidAddress }
        manager.timeout = 30; return manager
    }
    private func connection(_ path: String) async throws -> (SMB2Manager, String, String) {
        try Task.checkCancellation(); guard !closed else { throw NetworkFailure.cancelled }
        let path = try ResourceLocation.normalized(path)
        let parts = path.split(separator: "/").map(String.init)
        let share = source.share.isEmpty ? parts.first ?? "" : source.share
        guard !share.isEmpty else { throw NetworkFailure.invalidAddress }
        let relative = source.share.isEmpty ? parts.dropFirst().joined(separator: "/") : path
        let fullPath = [source.subpath, relative].filter { !$0.isEmpty }.joined(separator: "/")
        if connections[share] == nil {
            let client = try manager(); let encrypted = source.encryptedSMB
            connections[share] = Task { try await client.connectShare(name: share, encrypted: encrypted); return client }
        }
        guard let pending = connections[share] else { throw NetworkFailure.offline }
        do {
            let client = try await pending.value
            guard !closed else { try? await client.disconnectShare(); throw NetworkFailure.cancelled }
            do { try await client.echo() }
            catch { try? await client.disconnectShare(); try await client.connectShare(name: share, encrypted: source.encryptedSMB) }
            source.recordDiagnostic(.open, phase: .connect, outcome: .ok)
            return (client, fullPath, share)
        } catch {
            source.recordDiagnostic(.open, failure: DiagnosticError.classify(error), phase: .connect)
            connections[share] = nil; throw map(error)
        }
    }
    private func map(_ error: Error) -> NetworkFailure {
        if let error = error as? NetworkFailure { return error }
        if error is CancellationError { return .cancelled }
        let code = (error as NSError).code
        if code == 13 || code == 1 { return .permission }; if code == 2 { return .notFound }; if code == 17 { return .conflict }
        return .offline
    }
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
        if source.share.isEmpty {
            guard !source.encryptedSMB else { throw NetworkFailure.invalidAddress }
            let client = try manager(); defer { Task { try? await client.disconnectShare() } }
            let shares = try await client.listShares()
            source.recordDiagnostic(.list, phase: .response, outcome: .ok, detailCode: .sharesEnumerated)
            source.recordDiagnostic(.list, phase: .parse, outcome: .ok, detailCode: .listing(shares.count))
            return nil
        }
        let (client, path, share) = try await connection("")
        _ = try await client.contentsOfDirectory(atPath: path)
        if source.allowWrites {
            // User explicitly enables the documented create/remove capability probe in the source editor.
            let probe = [path, ".localviewer-write-probe-" + UUID().uuidString].filter { !$0.isEmpty }.joined(separator: "/")
            do { try await client.createDirectory(atPath: probe); try await client.removeDirectory(atPath: probe, recursive: false); writable.insert(share) }
            catch { writable.remove(share); throw map(error) }
        }
        return nil
    }
    func list(_ path: String, query: String, sort: ServerSort) async throws -> RemotePage {
        do {
            let result = try await listImpl(path, query: query, sort: sort)
            source.recordDiagnostic(.list, phase: .complete, outcome: .ok, detailCode: .listing(result.entries.count))
            return result
        } catch {
            source.recordDiagnostic(.list, failure: DiagnosticError.classify(error), phase: .response)
            throw error
        }
    }
    private func listImpl(_ path: String, query: String, sort: ServerSort) async throws -> RemotePage {
        if source.share.isEmpty, path.isEmpty {
            guard !source.encryptedSMB else { throw NetworkFailure.invalidAddress }
            let client = try manager(); let shares = try await client.listShares(); try? await client.disconnectShare()
            source.recordDiagnostic(.list, phase: .response, outcome: .ok, detailCode: .sharesEnumerated)
            return RemotePage(entries: shares.map { RemoteEntry(id: $0.name, title: $0.name, path: $0.name, kind: .directory) })
        }
        let (client, fullPath, share) = try await connection(path)
        if source.allowWrites, !writable.contains(share) {
            let probe = [fullPath, ".localviewer-write-probe-" + UUID().uuidString].filter { !$0.isEmpty }.joined(separator: "/")
            do { try await client.createDirectory(atPath: probe); try await client.removeDirectory(atPath: probe, recursive: false); writable.insert(share) }
            catch { writable.remove(share) }
        }
        let values = try await client.contentsOfDirectory(atPath: fullPath)
        let capabilities = RemoteCapabilities.granted(source: source, serverWrites: writable.contains(share))
        let entries = try values.compactMap { value -> RemoteEntry? in
            guard let name = value[.nameKey] as? String, name != ".", name != "..", value[.isSymbolicLinkKey] as? Bool != true else { return nil }
            let child = try ResourceLocation.normalized([path, name].filter { !$0.isEmpty }.joined(separator: "/"))
            guard query.isEmpty || name.localizedCaseInsensitiveContains(query) else { return nil }
            let size = (value[.fileSizeKey] as? NSNumber)?.int64Value ?? 0
            let date = value[.contentModificationDateKey] as? Date ?? .distantPast
            return RemoteEntry(id: child, title: name, path: child, kind: MediaKind.classify(name, directory: value[.isDirectoryKey] as? Bool == true),
                               size: size, modified: date, validator: "\(size):\(date.timeIntervalSince1970)", capabilities: capabilities)
        }
        return RemotePage(entries: entries)
    }
    func stat(_ entry: RemoteEntry) async throws -> ResourceStat {
        let (client, path, share) = try await connection(entry.path)
        let value = try await client.attributesOfItem(atPath: path)
        guard value[.isSymbolicLinkKey] as? Bool != true else { throw NetworkFailure.permission }
        let size = (value[.fileSizeKey] as? NSNumber)?.int64Value ?? 0; let date = value[.contentModificationDateKey] as? Date ?? .distantPast
        return ResourceStat(size: size, validator: "\(size):\(date.timeIntervalSince1970)", capabilities: RemoteCapabilities.granted(source: source, serverWrites: writable.contains(share)))
    }
    func read(_ entry: RemoteEntry, range: Range<Int64>, validator: String?) async throws -> Data {
        _ = try HTTPRangeRules.header(range)
        let stat = try await stat(entry); guard validator == nil || validator == stat.validator else { throw NetworkFailure.changed }
        let (client, path, _) = try await connection(entry.path)
        let cancellation = SMBOperationCancellation()
        return try await withTaskCancellationHandler(operation: {
            let data = try await client.contents(atPath: path, range: UInt64(range.lowerBound)..<UInt64(range.upperBound), progress: { _, _ in cancellation.active })
            try Task.checkCancellation(); return data
        }, onCancel: { cancellation.cancel() })
    }
    func stream(_ entry: RemoteEntry) throws -> MediaResource { throw NetworkFailure.rangeUnsupported }
    func artworkBytes(_ entry: RemoteEntry, limit: Int) async throws -> Data { try await imageBytes(entry, limit: limit) }
    func imageBytes(_ entry: RemoteEntry, limit: Int) async throws -> Data {
        let initial = try await stat(entry)
        guard initial.size > 0 else { throw NetworkFailure.changed }
        guard initial.size <= Int64(limit) else { throw NetworkFailure.tooLarge }
        if let validator = entry.validator { guard validator == initial.validator else { throw NetworkFailure.changed } }
        var bytes = Data(), offset: Int64 = 0
        while offset < initial.size {
            try Task.checkCancellation()
            let end = min(initial.size, offset + HTTPRangeRules.chunkSize)
            let chunk = try await read(entry, range: offset..<end, validator: initial.validator)
            guard chunk.count == Int(end - offset), chunk.count <= limit - bytes.count else { throw NetworkFailure.changed }
            bytes.append(chunk); offset = end
        }
        let final = try await stat(entry)
        guard initial.size == final.size, initial.validator == final.validator else { throw NetworkFailure.changed }
        try GalleryBudget.validate(count: bytes.count, expected: initial.size, limit: limit)
        return bytes
    }
    func download(_ entry: RemoteEntry, to destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let stat = try await stat(entry); let handle = try FileHandle(forWritingTo: destination); defer { try? handle.close() }
        try handle.truncate(atOffset: 0); var offset: Int64 = 0
        guard stat.size <= RemoteCache.fileLimit else { throw NetworkFailure.tooLarge }
        while offset < stat.size {
            try Task.checkCancellation()
            let data = try await read(entry, range: offset..<min(offset + HTTPRangeRules.chunkSize, stat.size), validator: stat.validator)
            guard !data.isEmpty else { throw NetworkFailure.changed }; try handle.write(contentsOf: data)
            offset += Int64(data.count); progress(offset, stat.size)
        }
    }
    private func require(_ capability: SourceCapabilities, path: String) async throws -> (SMB2Manager, String) {
        let (client, fullPath, share) = try await connection(path)
        guard source.allowWrites else { throw NetworkFailure.readOnly }
        if !writable.contains(share) {
            let parent = (fullPath as NSString).deletingLastPathComponent
            let probe = [parent, ".localviewer-write-probe-" + UUID().uuidString].filter { !$0.isEmpty }.joined(separator: "/")
            do { try await client.createDirectory(atPath: probe); try await client.removeDirectory(atPath: probe, recursive: false); writable.insert(share) }
            catch { throw map(error) }
        }
        try source.require(capability, granted: RemoteCapabilities.granted(source: source, serverWrites: writable.contains(share)))
        return (client, fullPath)
    }
    func upload(_ local: URL, path: String, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let (client, fullPath) = try await require(.upload, path: path)
        do { _ = try await client.attributesOfItem(atPath: fullPath); throw NetworkFailure.conflict }
        catch { guard map(error) == .notFound else { throw map(error) } }
        let staging = fullPath + ".lv-upload-" + UUID().uuidString
        let cancellation = SMBOperationCancellation()
        let total = Int64(try local.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        do {
            try await withTaskCancellationHandler(operation: {
                try await client.uploadItem(at: local, toPath: staging, progress: { bytes in progress(bytes, total); return cancellation.active })
                try Task.checkCancellation()
            }, onCancel: { cancellation.cancel() })
            try await client.moveItem(atPath: staging, toPath: fullPath)
        } catch { try? await client.removeFile(atPath: staging); throw map(error) }
    }
    func mkdir(_ path: String) async throws { let (client, fullPath) = try await require(.upload, path: path); try await client.createDirectory(atPath: fullPath) }
    func move(_ entry: RemoteEntry, destination: String) async throws {
        let (client, path) = try await require(.rename, path: entry.path); let (_, target, _) = try await connection(destination)
        try await client.moveItem(atPath: path, toPath: target)
    }
    func delete(_ entry: RemoteEntry) async throws {
        let (client, path) = try await require(.delete, path: entry.path)
        // Never recursively remove a directory whose contents were not individually confirmed.
        if entry.isDirectory { try await client.removeDirectory(atPath: path, recursive: false) } else { try await client.removeFile(atPath: path) }
    }
    func close() async {
        closed = true; let tasks = Array(connections.values); connections = [:]; writable = []
        for task in tasks { if let client = try? await task.value { try? await client.disconnectShare() }; task.cancel() }
    }
}
