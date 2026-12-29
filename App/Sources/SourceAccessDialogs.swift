import SwiftUI

struct SourceAccessOption: View {
    let title: String
    let icon: String
    var summary: String?
    let action: () -> Void
    @Environment(\.themeTokens) private var theme
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                LVMaterialIcon(name: icon).padding(7).frame(width: 36, height: 36)
                    .foregroundColor(theme.onSecondaryContainer).background(theme.secondaryContainer, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(title)).font(.system(size: 14, weight: .medium)).foregroundColor(theme.onSurface)
                    if let summary = summary { Text(LocalizedStringKey(summary)).font(.system(size: 12)).foregroundColor(theme.onSurfaceVariant) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(12).background(theme.surfaceContainerHighest, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }
}
@MainActor struct AddMediaSourceDialog: View {
    @ObservedObject var model: AppModel
    @Environment(\.lvDismiss) private var close
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("add_media_source").font(.system(size: 22)).padding(4)
                VStack(spacing: 8) {
                    ForEach(SourceAccessAction.allCases, id: \.rawValue) { option in
                        SourceAccessOption(title: option.title, icon: option.icon, summary: option.summary) { model.chooseSource(option) }
                    }
                }.padding(.top, 10)
                HStack { Spacer(); Button("cancel", action: close).frame(minHeight: 48) }.padding(.top, 4)
            }.padding(16)
        }
    }
}
@MainActor struct NetworkSourceChooser: View {
    @ObservedObject var model: AppModel
    var includeSMB = false
    @Environment(\.lvDismiss) private var close
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("network_add_source").font(.system(size: 24))
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(SourceUIRules.network(includeSMB: includeSMB), id: \.rawValue) { kind in
                        SourceAccessOption(title: kind == .navidrome ? "network_kind_navidrome" : kind == .smb ? "network_add_smb" : kind.rawValue + "_add",
                                           icon: kind == .smb ? "Lan" : kind == .opds ? "OPDS" : kind.rawValue.capitalized) { model.editNetwork(kind) }
                    }
                }
            }
            HStack { Spacer(); Button("cancel", action: close).frame(minHeight: 48) }
        }.padding(24)
    }
}
@MainActor struct LocalSourceAccessDialog: View {
    @ObservedObject var model: AppModel
    var library: Bool
    @State private var browseOnly = false
    @Environment(\.lvDismiss) private var close
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(LocalizedStringKey(library ? "add_library_source" : "add_folder_source")).font(.system(size: 22)).padding(4)
                ForEach(SourceUIRules.local, id: \.rawValue) { option in
                    SourceAccessOption(title: option.title, icon: option.icon, summary: option.summary) {
                        model.chooseSource(option, libraryRole: library && !browseOnly)
                    }
                }
                if library { Toggle("source_browse_only", isOn: $browseOnly).padding(.top, 8) }
                HStack { Spacer(); Button("cancel", action: close).frame(minHeight: 48) }
            }.padding(16)
        }
    }
}

@MainActor extension AppModel {
    private static let sourceDialogID = UUID()
    func showAddMediaSources() {
        dialogs.present(id: Self.sourceDialogID, kind: .basic, close: {}) { AnyView(AddMediaSourceDialog(model: self)) }
    }
    func showNetworkChooser(includeSMB: Bool = false) {
        dialogs.present(id: Self.sourceDialogID, kind: .alert, close: {}) { AnyView(NetworkSourceChooser(model: self, includeSMB: includeSMB)) }
    }
    func showLocalSources(library: Bool) {
        dialogs.present(id: Self.sourceDialogID, kind: .basic, close: {}) { AnyView(LocalSourceAccessDialog(model: self, library: library)) }
    }
    func editNetwork(_ kind: SourceKind, source: NetworkSource? = nil) {
        var value = source ?? NetworkSource(); value.kind = kind
        dialogs.present(id: Self.sourceDialogID, kind: .network, close: {}) { AnyView(SourceEditor(workspace: self.network, source: value)) }
    }
    func showTransfers() {
        dialogs.present(id: Self.sourceDialogID, kind: .task, transparent: true, close: {}) {
            AnyView(NavigationStack { TransferPanel(workspace: self.network, center: self.network.transfers) })
        }
    }
    func showThemeSelector() {
        dialogs.dismissAll(); router.panel = false; router.selected = .library; router.libraryPath = []
        // A restored pre-build8 appearance route must not leave a blank page in
        // one of the still-live navigation stacks after returning to Library.
        router.settingsPath.removeAll { $0 == .settings("appearance") }
        router.browsePath.removeAll { $0 == .settings("appearance") }
        router.historyPath.removeAll { $0 == .settings("appearance") }
        dialogs.present(id: Self.sourceDialogID, kind: .task, transparent: true, close: {}) {
            AnyView(ThemeSelectorDialog(theme: self.theme, preferences: self.preferences))
        }
    }
    func chooseSource(_ action: SourceAccessAction, libraryRole: Bool = true) {
        switch action {
        case .smb: editNetwork(.smb)
        case .webDAV, .openList: editNetwork(.webDAV)
        case .catalog: showNetworkChooser()
        case .theme: showThemeSelector()
        case .deviceMedia:
            dialogs.dismissAll(); selectingPhotos = true
        case .deviceMusic:
            dialogs.dismissAll(); importingAudioOnly = true; importFolder = false; importing = true
        case .folderMedia:
            dialogs.dismissAll(); authorizingLibraryRole = libraryRole; authorizing = true
        case .folderFiles:
            dialogs.present(id: Self.sourceDialogID, kind: .basic, close: {}) {
                AnyView(FileSourceChoice(model: self, libraryRole: libraryRole))
            }
        case .backup:
            dialogs.dismissAll(); selectingBackup = true
        }
    }
}
@MainActor private struct FileSourceChoice: View {
    @ObservedObject var model: AppModel
    let libraryRole: Bool
    @Environment(\.lvDismiss) private var close
    var body: some View {
        VStack(spacing: 8) {
            Text("source_access_folder_files").font(.system(size: 22)).frame(maxWidth: .infinity, alignment: .leading)
            SourceAccessOption(title: "authorize_folder", icon: "Inventory2") {
                close(); model.authorizingLibraryRole = libraryRole; model.authorizing = true
            }
            SourceAccessOption(title: "import_files", icon: "FileDownload") {
                close(); model.importingAudioOnly = false; model.importFolder = false; model.importing = true
            }
            HStack { Spacer(); Button("cancel", action: close).frame(minHeight: 48) }
        }.padding(16)
    }
}
