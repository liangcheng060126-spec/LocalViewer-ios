import SwiftUI

@MainActor struct RestorePreview: View {
    @ObservedObject var model: AppModel
    let payload: BackupPayload
    let completed: () -> Void
    @Environment(\.themeTokens) private var theme
    @State private var mode: RestoreMode = .merge
    @State private var selection: BackupSelection
    @State private var confirming = false
    @State private var working = false
    @State private var failed = false
    init(model: AppModel, payload: BackupPayload, completed: @escaping () -> Void) {
        self.model = model; self.payload = payload; self.completed = completed
        _selection = State(initialValue: payload.selection)
    }
    var body: some View {
        let summary = RestoreSummary(payload.selected(selection))
        Group {
            Group {
                Text("backup_preview").font(.headline).foregroundColor(theme.primary)
                LabeledContent("backup_library", value: String(summary.books))
                LabeledContent("backup_history", value: String(summary.histories))
                LabeledContent("backup_progress", value: String(summary.progress))
                LabeledContent("backup_favorites", value: String(summary.favorites))
                LabeledContent("backup_sources", value: String(summary.sources))
                LabeledContent("backup_music", value: String(summary.playlists))
                LabeledContent("backup_credentials", value: String(summary.credentials))
                LabeledContent("backup_associations_affected", value: String(affectedAssociations))
                if let store = model.store { LabeledContent("backup_missing_media", value: String(RestoreSummary.missingMedia(payload.selected(selection).books, root: store.root))) }
            }
            DisclosureGroup("backup_select_parts") {
                BackupPartitions(selection: $selection, available: payload.selection)
                Toggle("backup_credentials", isOn: $selection.credentials).disabled(!payload.selection.credentials || !selection.sources)
            }
            Picker("backup_restore_mode", selection: $mode) { ForEach(RestoreMode.allCases, id: \.rawValue) { Text(LocalizedStringKey("backup_mode_" + $0.rawValue)).tag($0) } }
            Text("backup_restore_help").font(.footnote)
            Button("backup_restore_confirm", role: .destructive) { confirming = true }.disabled(working || model.busy)
            if working { ProgressView("loading") }
        }.lvConfirmationDialog("backup_restore_confirm", isPresented: $confirming, titleVisibility: .visible) {
            Button("backup_restore_confirm", role: .destructive) {
                working = true
                Task { @MainActor in
                    defer { working = false }
                    do { try await RestoreService.apply(payload.selected(selection), mode: mode, model: model); completed() }
                    catch { failed = true }
                }
            }
            Button("cancel", role: .cancel) {}
        }.lvAlert("backup_title", isPresented: $failed) { Button("ok") {} } message: { Text("backup_restore_failed") }
            .onChange(of: selection.sources) { value in if !value { selection.credentials = false } }
    }
    private var affectedAssociations: Int {
        var current = BackupPayload(); current.catalog = model.catalog
        current.networkLinks = model.network.items; current.remotePlayback = model.network.persistedPlayback
        return RestorePlan.affectedAssociations(current: current, incoming: payload.selected(selection), mode: mode)
    }
}
