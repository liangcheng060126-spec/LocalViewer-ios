import SwiftUI
import UIKit

@main @MainActor struct LocalViewerReaderApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            AppShell(model: model)
                .onOpenURL { model.importURLs([$0]) }
                .task { if let store = model.store { model.diagnostics.scheduleAutomatic(store: store) } }
                .onChange(of: scenePhase) { phase in
                    model.playback.background(phase == .background)
                    if phase != .active { model.diagnostics.cancel() }
                    else if let store = model.store { model.diagnostics.scheduleAutomatic(store: store) }
                }
        }
    }
}
