import SwiftUI
import UIKit

@main @MainActor struct LocalViewerReaderApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var privacy = PrivacyController()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            ZStack {
                AppShell(model: model).opacity(privacy.shieldsContent ? 0 : 1)
                    .allowsHitTesting(!privacy.shieldsContent).accessibilityHidden(privacy.shieldsContent)
                if privacy.shieldsContent { PrivacyCoverView(blur: false, locked: true, unlock: { privacy.unlock() }) }
            }
                .onOpenURL { url in if url.pathExtension.lowercased() == "lvbackup" { model.incomingBackup = url } else { model.importURLs([url]) } }
                .sheet(isPresented: Binding(get: { model.incomingBackup != nil }, set: { if !$0 { model.incomingBackup = nil } })) {
                    NavigationStack { BackupSettings(model: model, initialURL: model.incomingBackup).toolbar { ToolbarItem(placement: .cancellationAction) { Button("done") { model.incomingBackup = nil } } } }.modifier(AppTheme(theme: model.theme))
                }
                .onAppear { privacy.active() }
                .onChange(of: model.catalog.privacyPolicy) { _ in privacy.active() }
                .task { await model.refresh(); if let store = model.store { model.diagnostics.scheduleAutomatic(store: store) } }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in privacy.inactive() }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in privacy.active() }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in privacy.background() }
                .onChange(of: scenePhase) { phase in
                    model.playback.background(phase == .background)
                    if phase != .active { model.diagnostics.cancel() }
                    else if let store = model.store { model.diagnostics.scheduleAutomatic(store: store) }
                }
        }
    }
}
