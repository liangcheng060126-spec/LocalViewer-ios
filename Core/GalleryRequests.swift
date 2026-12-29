import Foundation

enum GalleryPriority: Int, Comparable, Sendable {
    case visible, action, prefetch, thumbnail
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

// The same scheduler is used by the app and controllable Core tests. Slots and
// subscriptions are installed before starting work; completion is task-ID scoped.
actor GalleryRequests<Value: Sendable> {
    private struct Subscriber {
        let continuation: CheckedContinuation<Value, Error>
        let priority: GalleryPriority
    }
    private struct Job {
        let id: UUID
        let source: UUID
        let limit: Int
        var priority: GalleryPriority
        var subscribers: [UUID: Subscriber]
        let work: @Sendable () async throws -> Value
        var task: Task<Void, Never>?
    }
    private var jobs: [String: Job] = [:]
    private var sequence: [String] = []
    private var active = 0
    private var activeSources: [UUID: Int] = [:]
    private var background = 0
    func value(key: String, source: UUID, limit: Int, priority: GalleryPriority, work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let subscriber = UUID()
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                if var existing = jobs[key] {
                    existing.subscribers[subscriber] = Subscriber(continuation: continuation, priority: priority)
                    existing.priority = min(existing.priority, priority)
                    jobs[key] = existing
                } else {
                    jobs[key] = Job(id: UUID(), source: source, limit: max(1, min(2, limit)), priority: priority, subscribers: [subscriber: Subscriber(continuation: continuation, priority: priority)], work: work)
                    sequence.append(key)
                }
                if priority < .prefetch, let victim = jobs.first(where: { _, job in
                    job.task != nil && job.priority >= .prefetch && (active >= 3 || (job.source == source && activeSources[source, default: 0] >= max(1, min(2, limit))))
                }) { finish(key: victim.key, id: victim.value.id, result: .failure(CancellationError())) }
                pump()
            }
        }, onCancel: { Task { await self.cancel(key: key, subscriber: subscriber) } })
    }
    private func cancel(key: String, subscriber: UUID) {
        guard var job = jobs[key], let waiter = job.subscribers.removeValue(forKey: subscriber) else { return }
        waiter.continuation.resume(throwing: CancellationError())
        job.priority = job.subscribers.values.map(\.priority).min() ?? .thumbnail
        jobs[key] = job
        if job.subscribers.isEmpty { finish(key: key, id: job.id, result: .failure(CancellationError())) }
    }
    private func pump() {
        let ordered = sequence.sorted { (jobs[$0]?.priority ?? .thumbnail) < (jobs[$1]?.priority ?? .thumbnail) }
        for key in ordered {
            guard active < 3, var job = jobs[key], job.task == nil,
                  activeSources[job.source, default: 0] < job.limit,
                  job.priority < .prefetch || background < 1 else { continue }
            active += 1; activeSources[job.source, default: 0] += 1
            // Capture the running priority separately: subscribers may promote a job.
            let startedBackground = job.priority >= .prefetch
            if startedBackground { background += 1 }; runningBackground[job.id] = startedBackground
            let id = job.id, work = job.work
            job.task = Task {
                let result: Result<Value, Error>
                do { result = .success(try await work()) } catch { result = .failure(error) }
                self.completed(key: key, id: id, background: startedBackground, result: result)
            }
            jobs[key] = job
        }
    }
    private var abandoned: [UUID: (UUID, Bool)] = [:]
    private func completed(key: String, id: UUID, background wasBackground: Bool, result: Result<Value, Error>) {
        if let old = abandoned.removeValue(forKey: id) { release(source: old.0, background: old.1); pump(); return }
        guard let job = jobs[key], job.id == id else { return }
        runningBackground.removeValue(forKey: id)
        release(source: job.source, background: wasBackground)
        jobs.removeValue(forKey: key); sequence.removeAll { $0 == key }
        for waiter in job.subscribers.values { waiter.continuation.resume(with: result) }
        pump()
    }
    private func release(source: UUID, background wasBackground: Bool) {
        active -= 1; activeSources[source, default: 0] -= 1
        if wasBackground { background -= 1 }
    }
    private func finish(key: String, id: UUID, result: Result<Value, Error>) {
        guard let job = jobs[key], job.id == id else { return }
        jobs.removeValue(forKey: key); sequence.removeAll { $0 == key }
        if let task = job.task {
            // A cancelled read still owns its physical slot until it unwinds.
            // Determine background from start rather than promoted priority.
            abandoned[id] = (job.source, runningBackground[id] ?? false)
            task.cancel()
        }
        runningBackground.removeValue(forKey: id)
        for waiter in job.subscribers.values { waiter.continuation.resume(with: result) }
        pump()
    }
    private var runningBackground: [UUID: Bool] = [:]
    func subscriptionCount(key: String) -> Int { jobs[key]?.subscribers.count ?? 0 }
    func invalidate(source: UUID? = nil) {
        for (key, job) in Array(jobs) where source == nil || job.source == source { finish(key: key, id: job.id, result: .failure(CancellationError())) }
    }
}
