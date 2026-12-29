import Foundation
import Combine

enum TransferDirection: String { case download, upload }
struct TransferJob: Identifiable {
    var id = UUID()
    let sourceID: UUID
    let revision: Int
    let entry: RemoteEntry
    let direction: TransferDirection
    var local: URL?
    var state: TransferState = .queued
    var bytes: Int64 = 0
    var total: Int64 = 0
    var error: NetworkFailure?
    var openWhenComplete = false
    var book: Book?
}

@MainActor final class TransferCenter: ObservableObject {
    @Published private(set) var jobs: [TransferJob] = []
    private weak var workspace: NetworkWorkspace?
    // Paused/cancelled tasks continue to occupy a slot until the underlying operation actually settles.
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var loadFailed = false
    var hasUnfinishedTasks: Bool { loadFailed || !tasks.isEmpty || jobs.contains { !$0.state.terminal } }
    init(workspace: NetworkWorkspace) {
        self.workspace = workspace
        do {
            let root = try Self.root()
            for source in workspace.sources {
                let encoded = try workspace.credentials.read(source.id, .transferQueue)
                if !encoded.isEmpty {
                    guard encoded.utf8.count <= 1024 * 1024 else { throw NetworkFailure.tooLarge }
                    let records = try JSONDecoder().decode([SecureTransferRecord].self, from: Data(encoded.utf8))
                    for record in records where record.revision == source.revision {
                        jobs.append(try record.restore(source: source, root: root, books: workspace.model?.books ?? []))
                    }
                }
            }
            guard Set(jobs.map(\.id)).count == jobs.count else { throw NetworkFailure.malformed }
        } catch { loadFailed = true; jobs = []; workspace.failure = HTTPTransport.failure(error) }
    }
    private static func root() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }
    private func persist() {
        guard let workspace = workspace else { return }
        do {
            let root = try Self.root()
            for source in workspace.sources {
                let selected = jobs.filter { $0.sourceID == source.id }
                let records = selected.map { SecureTransferRecord($0, root: root) }
                let encoded = try JSONEncoder().encode(records)
                guard encoded.count <= 1024 * 1024 else { throw NetworkFailure.tooLarge }
                try workspace.credentials.write(String(decoding: encoded, as: UTF8.self), id: source.id, field: .transferQueue)
            }
        } catch { workspace.failure = HTTPTransport.failure(error) }
    }
    @discardableResult func download(_ entry: RemoteEntry, source: NetworkSource, open: Bool) throws -> UUID {
        guard workspace?.model?.busy != true else { throw BackupFailure.conflict }
        guard jobs.count < 256 else { throw NetworkFailure.tooLarge }
        guard !entry.isDirectory else { throw NetworkFailure.malformed }
        if let previous = jobs.first(where: { $0.sourceID == source.id && $0.revision == source.revision && $0.entry.id == entry.id && $0.direction == .download && !$0.state.terminal }) { return previous.id }
        let job = TransferJob(sourceID: source.id, revision: source.revision, entry: entry, direction: .download, openWhenComplete: open)
        jobs.append(job); persist(); schedule(); return job.id
    }
    func upload(_ file: URL, source: NetworkSource, directory: String) throws {
        guard workspace?.model?.busy != true else { throw BackupFailure.conflict }
        guard jobs.count < 256 else { throw NetworkFailure.tooLarge }
        guard source.allowWrites, !source.catalogReadOnly else { throw NetworkFailure.readOnly }
        let access = file.startAccessingSecurityScopedResource(); defer { if access { file.stopAccessingSecurityScopedResource() } }
        let name = TransferRules.safeFilename(file.lastPathComponent, fallback: UUID().uuidString)
        let stage = try Self.root().appendingPathComponent("LVUploads", isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        let snapshot = stage.appendingPathComponent(name)
        do {
            try LibraryStore.validateImportTree(file); try FileManager.default.copyItem(at: file, to: snapshot)
            guard try snapshot.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw NetworkFailure.malformed }
        } catch { try? FileManager.default.removeItem(at: stage); throw error }
        let path = try ResourceLocation.normalized([directory, name].filter { !$0.isEmpty }.joined(separator: "/"))
        jobs.append(TransferJob(sourceID: source.id, revision: source.revision, entry: RemoteEntry(id: path, title: name, path: path, kind: .file), direction: .upload, local: snapshot))
        persist(); schedule()
    }
    func event(_ id: UUID, _ event: TransferEvent) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), let state = try? TransferRules.applying(event, to: jobs[index].state) else { return }
        jobs[index].state = state; jobs[index].error = nil
        if state == .paused || state == .cancelled { tasks[id]?.cancel() }
        if state == .cancelled, tasks[id] == nil { cleanup(jobs[index]) }
        persist(); schedule()
    }
    func remove(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }), job.state.terminal || job.state == .failed else { return }
        guard tasks[id] == nil else { return }; cleanup(job); jobs.removeAll { $0.id == id }; persist()
    }
    func cancelSource(_ id: UUID) async {
        let ids = jobs.filter { $0.sourceID == id && !$0.state.terminal }.map(\.id)
        for id in ids { event(id, .cancel) }
        let pending = ids.compactMap { tasks[$0] }; for task in pending { await task.value }
    }
    private func schedule() {
        guard let workspace = workspace else { return }
        for index in jobs.indices where jobs[index].state == .queued && tasks[jobs[index].id] == nil {
            let running = jobs.filter { tasks[$0.id] != nil }.map(\.sourceID)
            guard let source = workspace.sources.first(where: { $0.id == jobs[index].sourceID && $0.revision == jobs[index].revision }) else { jobs[index].state = .cancelled; cleanup(jobs[index]); continue }
            guard TransferRules.mayStart(source: source.id, running: running, sourceLimit: source.concurrency) else { continue }
            jobs[index].state = .running
            let job = jobs[index]
            tasks[job.id] = Task { [weak self] in
                guard let self = self else { return }
                do { try await self.run(job, source: source); self.finish(job.id, error: nil) }
                catch { self.finish(job.id, error: HTTPTransport.failure(error)) }
            }
        }
    }
    private func report(_ id: UUID, bytes: Int64, total: Int64) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].state == .running else { return }
        jobs[index].bytes = max(0, bytes); jobs[index].total = max(0, total)
    }
    private func run(_ job: TransferJob, source: NetworkSource) async throws {
        guard let workspace = workspace else { throw NetworkFailure.cancelled }
        let provider = try workspace.provider(source.id)
        let progress: @Sendable (Int64, Int64) -> Void = { [weak self] bytes, total in Task { @MainActor [weak self] in self?.report(job.id, bytes: bytes, total: total) } }
        if job.direction == .upload {
            guard let file = job.local else { throw NetworkFailure.notFound }
            try await provider.upload(file, path: job.entry.path, progress: progress); return
        }
        let stat = try await provider.stat(job.entry)
        let file = try await workspace.cache.prepare(source: source, entry: job.entry, stat: stat)
        guard let index = jobs.firstIndex(where: { $0.id == job.id }) else { throw NetworkFailure.cancelled }; jobs[index].local = file
        persist()
        do {
            let handle = try FileHandle(forWritingTo: file); defer { try? handle.close() }
            var offset = Int64(try handle.seekToEnd())
            if offset > stat.size, stat.size > 0 { try handle.truncate(atOffset: 0); offset = 0 }
            if stat.size > 0 {
                do {
                    while offset < stat.size {
                        try Task.checkCancellation()
                        let data = try await provider.read(job.entry, range: offset..<min(stat.size, offset + HTTPRangeRules.chunkSize), validator: stat.validator)
                        guard !data.isEmpty else { throw NetworkFailure.changed }; try handle.write(contentsOf: data)
                        offset += Int64(data.count); progress(offset, stat.size)
                    }
                } catch NetworkFailure.rangeUnsupported {
                    try await provider.download(job.entry, to: file, progress: progress)
                } catch NetworkFailure.tooLarge {
                    // A server ignoring Range may advertise the full content length before a bounded read.
                    try await provider.download(job.entry, to: file, progress: progress)
                }
            } else { try await provider.download(job.entry, to: file, progress: progress) }
            try Task.checkCancellation()
            guard workspace.sources.contains(where: { $0.id == source.id && $0.revision == source.revision }), let store = workspace.model?.store else { throw NetworkFailure.changed }
            let final = try await provider.stat(job.entry)
            let actualSize = await workspace.cache.size(file)
            guard stat.size <= 0 || (actualSize == stat.size && final.size == stat.size),
                  stat.validator == nil || final.validator == stat.validator else { throw NetworkFailure.changed }
            let book = try await store.importDocument(file, charset: .automatic)
            try workspace.register(book, entry: job.entry, source: source)
            if let index = jobs.firstIndex(where: { $0.id == job.id }) { jobs[index].book = book }
            await workspace.cache.release(file); await workspace.model?.refresh()
            if job.openWhenComplete, let model = workspace.model, let item = model.media.first(where: { $0.book?.id == book.id && $0.sourceKind == source.kind }) { model.open(item) }
        } catch {
            await workspace.cache.release(file)
            if case NetworkFailure.changed = error { try? await workspace.cache.discard(file) }
            throw error
        }
    }
    private func finish(_ id: UUID, error: NetworkFailure?) {
        tasks[id] = nil
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { schedule(); return }
        if jobs[index].state == .running {
            jobs[index].state = error == nil ? .completed : .failed; jobs[index].error = error
        }
        if jobs[index].state.terminal { cleanup(jobs[index]) }
        persist(); schedule()
    }
    private func cleanup(_ job: TransferJob) {
        guard let file = job.local else { return }
        if job.direction == .upload { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        else if job.state == .cancelled, let workspace = workspace { Task { try? await workspace.cache.discard(file) } }
    }
}
