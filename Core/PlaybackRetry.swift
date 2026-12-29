import Foundation

// A session owns one monotonic deadline. Preparing never extends the budget.
struct NetworkPlaybackRetry {
    enum Action: Equatable { case none, wait(Double), prepare, pause }
    private(set) var deadline: Double?
    private(set) var nextProbe: Double?
    mutating func reset() { deadline = nil; nextProbe = nil }
    static func retryable(_ failure: PlaybackFailure, httpStatus: Int? = nil) -> Bool {
        guard httpStatus == nil else { return false }
        return failure == .network || failure == .timeout
    }
    mutating func update(failure: PlaybackFailure?, now: Double, active: Bool, playIntent: Bool, httpStatus: Int? = nil) -> Bool {
        guard active, let failure = failure, Self.retryable(failure, httpStatus: httpStatus) else { reset(); return false }
        guard playIntent else { reset(); return true }
        if deadline == nil { deadline = now + 180; nextProbe = now + 3 }
        return true
    }
    mutating func tick(now: Double, active: Bool, playIntent: Bool, playing: Bool, idleWithError: Bool) -> Action {
        guard active, playIntent, !playing else { reset(); return .none }
        guard let deadline = deadline, let next = nextProbe else { return .none }
        if now >= deadline { reset(); return .pause }
        if now < next { return .wait(min(next, deadline) - now) }
        nextProbe = min(now + 3, deadline)
        return idleWithError ? .prepare : .wait(min(3, deadline - now))
    }
}
