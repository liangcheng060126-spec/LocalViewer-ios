import Foundation

enum PrivacyCover: String, Codable, CaseIterable { case off, blur, opaque }
struct PrivacyPolicy: Codable, Equatable {
    var backgroundCover: PrivacyCover = .opaque
    var clearHistoryOnLaunch = false
    var clearSearchOnLaunch = false
    var serverArtwork = true
    var coverCache = true
    var appLock = false
    var unlockDelaySeconds = 0
}
final class PrivacyAuthorization: @unchecked Sendable {
    static let shared = PrivacyAuthorization()
    private let lock = NSLock()
    private var current = PrivacyPolicy()
    private var revision = 0
    var generation: Int { lock.lock(); defer { lock.unlock() }; return revision }
    var policy: PrivacyPolicy { lock.lock(); defer { lock.unlock() }; return current }
    func set(_ policy: PrivacyPolicy) { lock.lock(); defer { lock.unlock() }; if current != policy { revision += 1 }; current = policy }
}

// Shared at the actual commit point by both actors. A UI toggle becomes effective
// synchronously, before a queued actor write or asynchronous metadata result.
final class HistoryAuthorization: @unchecked Sendable {
    private let lock = NSLock()
    private var current = HistoryPolicy()
    private var revision = 0
    var generation: Int { lock.lock(); defer { lock.unlock() }; return revision }
    func set(_ policy: HistoryPolicy) { lock.lock(); defer { lock.unlock() }; if current != policy { revision += 1 }; current = policy }
    func permitsNavigation(generation: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        // A navigation snapshot mixes content/source categories. Persist only
        // when every represented category can be recorded.
        return generation == revision && current.enabled && current.recordDirectories &&
            current.enabledMask & 0x1FE == 0x1FE && (current.excludedSources ?? []).isEmpty && (current.excludedSourceIDs ?? []).isEmpty
    }
    func permits(_ item: MediaItem, generation: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }; return generation == revision && current.permits(item)
    }
    func permits(_ item: MediaItem) -> Bool { lock.lock(); defer { lock.unlock() }; return current.permits(item) }
    func permitsSearch() -> Bool { lock.lock(); defer { lock.unlock() }; return current.enabled && current.recordSearches }
    func permitsQueue(_ queue: MusicQueue) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return current.enabled && queue.entries.allSatisfy { current.permits($0.item) }
    }
}
