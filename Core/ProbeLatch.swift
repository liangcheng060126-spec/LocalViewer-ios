import Foundation

// All mutable state is lock protected. Resume outside the lock so a continuation
// cannot reenter this object while it is locked. Timeout and completion may race.
final class ProbeLatch: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<ProbeStatus, Never>?
    init(_ continuation: CheckedContinuation<ProbeStatus, Never>) { self.continuation = continuation }
    func finish(_ status: ProbeStatus) {
        lock.lock(); let next = continuation; continuation = nil; lock.unlock()
        next?.resume(returning: status)
    }
}
