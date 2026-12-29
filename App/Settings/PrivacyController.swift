import SwiftUI
import UIKit
import LocalAuthentication

// Separate window covers presented readers, players and document sheets too.
// Notification callbacks run synchronously before the OS takes its app snapshot.
@MainActor final class PrivacyController: ObservableObject {
    static var canLock: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }
    private var window: UIWindow?
    @Published private(set) var shieldsContent = true
    private var machine = PrivacyLockMachine(enabled: true)
    private var context: LAContext?
    func inactive() {
        machine.inactive(now: Date())
        let policy = PrivacyAuthorization.shared.policy
        if policy.backgroundCover != .off || policy.appLock { show(blur: policy.backgroundCover == .blur, locked: false) }
    }
    func active() {
        guard UIApplication.shared.applicationState == .active else { inactive(); return }
        let policy = PrivacyAuthorization.shared.policy
        machine.active(policy: policy, now: Date())
        render()
    }
    func background() {
        machine.background(); context?.invalidate(); context = nil
    }
    private func render() {
        shieldsContent = machine.state != .unlocked
        if shieldsContent { show(blur: false, locked: machine.state == .locked) }
        else { window?.isHidden = true; window = nil }
    }
    func unlock() {
        guard let request = machine.begin() else { return }
        let context = LAContext()
        self.context = context; render()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { machine.complete(request, success: false); render(); return }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: NSLocalizedString("privacy_unlock_reason", comment: "")) { [weak self] success, _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.machine.complete(request, success: success)
                if self.machine.foreground { self.render() }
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
struct PrivacyCoverView: View {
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
