import Foundation

// Authentication is persistent state; the OS snapshot cover is a separate concern.
struct PrivacyLockMachine {
    enum State: Equatable { case locked, authenticating, unlocked }
    private(set) var state: State
    private(set) var generation = 0
    private(set) var foreground = false
    private var inactiveAt: Date?
    private var pendingSuccess: Int?
    private var enabled: Bool
    init(enabled: Bool) { self.enabled = enabled; state = enabled ? .locked : .unlocked }
    mutating func active(policy: PrivacyPolicy, now: Date) {
        foreground = true
        if policy.appLock, !enabled { invalidate(); state = .locked }
        enabled = policy.appLock
        if !policy.appLock { invalidate(); state = .unlocked }
        else if let pending = pendingSuccess, pending == generation, state == .authenticating {
            state = .unlocked; pendingSuccess = nil
        } else if state == .unlocked, let inactiveAt = inactiveAt,
                  now.timeIntervalSince(inactiveAt) >= Double(policy.unlockDelaySeconds) { state = .locked }
        inactiveAt = nil
    }
    mutating func inactive(now: Date) {
        foreground = false
        if inactiveAt == nil { inactiveAt = now }
    }
    mutating func background() {
        if state == .authenticating { invalidate(); state = .locked }
    }
    mutating func begin() -> Int? {
        guard foreground, state == .locked else { return nil }
        generation += 1; state = .authenticating; return generation
    }
    mutating func complete(_ request: Int, success: Bool) {
        guard request == generation, state == .authenticating else { return }
        if success, !foreground { pendingSuccess = request; return }
        state = success ? .unlocked : .locked
    }
    private mutating func invalidate() { generation += 1; pendingSuccess = nil }
}
