import SwiftUI
import UIKit
import LocalAuthentication

// Separate window covers presented readers, players and document sheets too.
// Notification callbacks run synchronously before the OS takes its app snapshot.
@MainActor final class PrivacyController: ObservableObject {
    static var canLock: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }
    private var window: UIWindow?
    private var inactiveAt: Date?
    private var authenticatedAt: Date?
    private var authenticating = false
    func inactive() {
        if inactiveAt == nil { inactiveAt = Date() }
        let policy = PrivacyAuthorization.shared.policy
        if policy.backgroundCover != .off || policy.appLock { show(blur: policy.backgroundCover == .blur, locked: false) }
    }
    func active() {
        let policy = PrivacyAuthorization.shared.policy
        let elapsed = inactiveAt.map { Date().timeIntervalSince($0) } ?? .infinity
        if policy.appLock, authenticatedAt == nil || elapsed >= Double(policy.unlockDelaySeconds) {
            show(blur: false, locked: true)
        } else { window?.isHidden = true; window = nil }
        inactiveAt = nil
    }
    func unlock() {
        guard !authenticating else { return }; authenticating = true
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { authenticating = false; return }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: NSLocalizedString("privacy_unlock_reason", comment: "")) { [weak self] success, _ in
            Task { @MainActor in
                guard let self = self else { return }; self.authenticating = false
                if success { self.authenticatedAt = Date(); self.inactiveAt = nil; self.window?.isHidden = true; self.window = nil }
            }
        }
    }
    private func show(blur: Bool, locked: Bool) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let cover = window ?? UIWindow(windowScene: scene)
        cover.windowLevel = .alert + 1
        cover.rootViewController = UIHostingController(rootView: PrivacyCoverView(blur: blur, locked: locked, unlock: { [weak self] in self?.unlock() }))
        cover.backgroundColor = .clear; cover.rootViewController?.view.backgroundColor = .clear
        cover.isHidden = false; window = cover
    }
}
private struct PrivacyCoverView: View {
    let blur: Bool
    let locked: Bool
    let unlock: () -> Void
    var body: some View {
        ZStack {
            if blur { Rectangle().fill(.ultraThickMaterial).ignoresSafeArea() }
            else { Color(uiColor: .systemBackground).ignoresSafeArea() }
            VStack(spacing: 20) {
                Image(systemName: "lock.shield").font(.largeTitle)
                Text("privacy_protected")
                if locked { Button("privacy_unlock", action: unlock).buttonStyle(.borderedProminent) }
            }
        }.privacySensitive()
    }
}
