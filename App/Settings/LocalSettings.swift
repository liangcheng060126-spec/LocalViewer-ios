import SwiftUI

@MainActor struct LocalSettingsRoot: View {
    @ObservedObject var model: AppModel
    @Environment(\.themeTokens) private var theme
    var body: some View {
        LVScreen {
            VStack(spacing: 0) {
                LVTopAppBar(title: "settings")
                ScrollView {
                    VStack(spacing: 16) {
                        LVSettingsGroupCard("settings_appearance_usage") {
                            row("settings_general", icon: "gearshape", route: "general")
                            row("settings_video", icon: "play.rectangle", route: "video")
                            row("settings_music", icon: "music.note", route: "music")
                        }
                        LVSettingsGroupCard("settings_sources_storage") {
                            row("settings_sources", icon: "folder", route: "sources")
                            row("settings_downloads", icon: "arrow.down.circle", route: "downloads")
                            row("backup_title", icon: "externaldrive", route: "backup")
                        }
                        LVSettingsGroupCard("settings_security_system") {
                            row("settings_privacy", icon: "shield", route: "privacy")
                            row("settings_advanced", icon: "slider.horizontal.3", route: "advanced")
                            row("about", icon: "info.circle", route: "about")
                        }
                    }.padding(12)
                }
            }
        }
    }
    private func row(_ title: String, icon: String, route: String) -> some View {
        NavigationLink(value: AppRoute.settings(route)) {
            HStack(spacing: 16) { Image(systemName: icon).font(.system(size: 24)).foregroundColor(theme.primary).frame(width: 24); Text(LocalizedStringKey(title)); Spacer(); Image(systemName: "chevron.right").font(.system(size: 12)).foregroundColor(theme.onSurfaceVariant) }.frame(minHeight: 56).foregroundColor(theme.onSurface)
        }.buttonStyle(.plain)
    }
}
@MainActor struct LocalSettingsPage: View {
    @ObservedObject var model: AppModel
    let section: String
    var body: some View {
        Group {
            switch section {
            case "general": GeneralSettings(model: model, preferences: model.preferences)
            case "video": PlaybackSettings(coordinator: model.playback, preferences: model.playback.preferences, video: true)
            case "music": PlaybackSettings(coordinator: model.playback, preferences: model.playback.preferences, video: false)
            case "sources": SourceSettings(model: model)
            case "privacy": PrivacySettings(model: model)
            case "downloads": DownloadSettings(model: model)
            case "advanced": StorageSettings(model: model)
            case "backup": BackupSettings(model: model)
            case "appearance": ThemePicker(theme: model.theme)
            case "reader": SettingsView(preferences: model.preferences, diagnostics: nil, store: nil)
            case "filters": ReaderFilters(preferences: model.preferences)
            case "series":
                LVList {
                    ForEach(ComicSeries.grouped(model.media)) { series in
                        NavigationLink(value: AppRoute.series(series.id)) {
                            VStack(alignment: .leading) {
                                Text(series.title)
                                Text(series.writer ?? "").font(.caption)
                                Text(String(format: NSLocalizedString("series_chapter_count", comment: ""), series.chapters.count)).font(.caption)
                            }
                        }
                    }
                }.navigationTitle("comic_series")
            case "about": AboutSettings()
            default: Text("error_unavailable")
            }
        }.lvPage()
    }
}
@MainActor private struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var preferences: ReaderPreferences
    var body: some View {
        LVForm {
            Section("appearance") { NavigationLink("appearance", value: AppRoute.settings("appearance")); Toggle("navigation_persistent", isOn: bool("navigation_persistent")); Toggle("library_reselect_music", isOn: bool("library_reselect_music")) }
            Section("browse_grid") {
                Toggle("display_grid", isOn: bool("browser_grid"))
                Stepper("\(NSLocalizedString("grid_width", comment: "")): \(preferences.integer("browser_cell_width"))", value: int("browser_cell_width"), in: 50...200, step: 10)
                Picker("cover_ratio", selection: int("browser_ratio")) { ForEach(Array(CoverRatio.allCases.enumerated()), id: \.offset) { index, ratio in Text(LocalizedStringKey(ratio.label)).tag(index) } }
                Picker("subtitle", selection: int("browser_subtitle")) { ForEach(Array(SubtitleMode.allCases.enumerated()), id: \.offset) { index, mode in Text(LocalizedStringKey(mode.label)).tag(index) } }
                Button("reset_folder_overrides") { guard let index = model.index else { return }; model.execute { try await index.resetFolders() } }
            }
            Section("reader_settings") { NavigationLink("reader_settings", value: AppRoute.settings("reader")); NavigationLink("reader_filters", value: AppRoute.settings("filters")) }
            Section("trash") { NavigationLink("trash", value: AppRoute.trash) }
        }.scrollContentBackground(.hidden).navigationTitle("settings_general")
    }
    private func bool(_ key: String) -> Binding<Bool> { Binding(get: { preferences.bool(key) }, set: { preferences.set(key, $0) }) }
    private func int(_ key: String) -> Binding<Int> { Binding(get: { preferences.integer(key) }, set: { preferences.set(key, $0) }) }
}
@MainActor private struct SourceSettings: View {
    @ObservedObject var model: AppModel
    @State private var removing: UUID?
    var body: some View {
        LVList {
            Section("network_sources") { NavigationLink("network_sources") { NetworkSourceManager(workspace: model.network) } }
            Section("folders") {
                ForEach(model.catalog.sources) { source in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(source.name)
                        Text(LocalizedStringKey("source_" + source.availability.rawValue)).font(.caption).foregroundColor(.secondary)
                        Toggle("source_library_role", isOn: Binding(get: { source.libraryRole }, set: { value in var next = source; next.libraryRole = value; guard let index = model.index else { return }; model.execute { try await index.setSource(next, items: nil) } }))
                        HStack { Button("reauthorize") { model.replacingSource = source.id; model.authorizing = true }; Spacer(); Button("remove_source", role: .destructive) { removing = source.id } }.buttonStyle(.borderless)
                    }.padding(.vertical, 4)
                }
                Button("authorize_folder") { model.authorizing = true }
            }
            Button("refresh") { Task { await model.scanSources() } }
        }.scrollContentBackground(.hidden).navigationTitle("settings_sources")
            .confirmationDialog("remove_source_confirm", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                Button("remove_source", role: .destructive) { if let id = removing { model.removeSource(id) }; removing = nil }; Button("cancel", role: .cancel) {}
            }
    }
}
@MainActor private struct PrivacySettings: View {
    @ObservedObject var model: AppModel
    @State private var clearing = false
    var body: some View {
        LVForm {
            Section("history") {
                Toggle("history_record", isOn: Binding(get: { model.catalog.historyPolicy.enabled }, set: { value in var policy = model.catalog.historyPolicy; policy.enabled = value; model.policy(policy) }))
                Toggle("history_directories", isOn: Binding(get: { model.catalog.historyPolicy.recordDirectories }, set: { value in var policy = model.catalog.historyPolicy; policy.recordDirectories = value; model.policy(policy) }))
                Toggle("search_history_record", isOn: Binding(get: { model.catalog.historyPolicy.recordSearches }, set: { value in var policy = model.catalog.historyPolicy; policy.recordSearches = value; model.policy(policy) }))
                Picker("history_default_filter", selection: Binding(get: { model.catalog.historyPolicy.defaultCategory }, set: { value in var policy = model.catalog.historyPolicy; policy.defaultCategory = value; model.policy(policy) })) {
                    ForEach(HistoryCategory.allCases.filter { ![HistoryCategory.opds, .servers].contains($0) }, id: \.rawValue) { Text(LocalizedStringKey($0.label)).tag($0) }
                }
                ForEach([HistoryCategory.galleries, .videos, .music, .ebooks, .files], id: \.rawValue) { category in
                    Toggle(LocalizedStringKey(category.label), isOn: Binding(get: { model.catalog.historyPolicy.enabledMask & (1 << category.rawValue) != 0 }, set: { enabled in var policy = model.catalog.historyPolicy; if enabled { policy.enabledMask |= 1 << category.rawValue } else { policy.enabledMask &= ~(1 << category.rawValue) }; model.policy(policy) }))
                }
                DisclosureGroup("history_default_mask") {
                    ForEach([HistoryCategory.galleries, .videos, .music, .ebooks, .files], id: \.rawValue) { category in Toggle(LocalizedStringKey(category.label), isOn: Binding(get: { model.catalog.historyPolicy.defaultMask & (1 << category.rawValue) != 0 }, set: { enabled in var policy = model.catalog.historyPolicy; if enabled { policy.defaultMask |= 1 << category.rawValue } else { policy.defaultMask &= ~(1 << category.rawValue) }; model.policy(policy) })) }
                }
            }
            Section("history_cleanup") { Button("clear_history", role: .destructive) { clearing = true }; Button("clear_search_history", role: .destructive) { model.clearSearches() } }
            Section("privacy_sources") {
                ForEach(SourceKind.allCases, id: \.rawValue) { kind in
                    Toggle(LocalizedStringKey("privacy_source_" + kind.rawValue), isOn: Binding(get: { !(model.catalog.historyPolicy.excludedSources ?? []).contains(kind) }, set: { enabled in
                        var policy = model.catalog.historyPolicy
                        var excluded = Set(policy.excludedSources ?? []); if enabled { excluded.remove(kind) } else { excluded.insert(kind) }
                        policy.excludedSources = SourceKind.allCases.filter { excluded.contains($0) }; model.policy(policy)
                    }))
                }
                DisclosureGroup("privacy_specific_sources") {
                    ForEach(model.catalog.sources) { source in sourceHistory(source.id, name: source.name) }
                    ForEach(model.network.sources) { source in sourceHistory(source.id, name: source.name) }
                }
            }
            Section("privacy_options") {
                Picker("privacy_background", selection: privacy(\.backgroundCover)) { ForEach(PrivacyCover.allCases, id: \.rawValue) { Text(LocalizedStringKey("privacy_cover_" + $0.rawValue)).tag($0) } }
                Toggle("privacy_app_lock", isOn: privacy(\.appLock)).disabled(!PrivacyController.canLock)
                Picker("privacy_unlock_delay", selection: privacy(\.unlockDelaySeconds)) { Text("privacy_delay_immediate").tag(0); Text("privacy_delay_minute").tag(60); Text("privacy_delay_five_minutes").tag(300) }
                Toggle("privacy_clear_launch", isOn: privacy(\.clearHistoryOnLaunch))
                Toggle("privacy_clear_search_launch", isOn: privacy(\.clearSearchOnLaunch))
                Toggle("privacy_server_artwork", isOn: privacy(\.serverArtwork))
                Toggle("privacy_cover_cache", isOn: privacy(\.coverCache))
                Text("privacy_screen_boundary").font(.footnote)
            }
        }.scrollContentBackground(.hidden).navigationTitle("settings_privacy")
            .confirmationDialog("clear_history_confirm", isPresented: $clearing, titleVisibility: .visible) { Button("clear_history", role: .destructive) { model.clearHistory() }; Button("cancel", role: .cancel) {} }
    }
    private func privacy<T>(_ path: WritableKeyPath<PrivacyPolicy, T>) -> Binding<T> {
        Binding(get: { model.catalog.privacyPolicy[keyPath: path] }, set: { value in var policy = model.catalog.privacyPolicy; policy[keyPath: path] = value; model.privacy(policy) })
    }
    private func sourceHistory(_ id: UUID, name: String) -> some View {
        Toggle(name, isOn: Binding(get: { !(model.catalog.historyPolicy.excludedSourceIDs ?? []).contains(id) }, set: { enabled in
            var policy = model.catalog.historyPolicy, excluded = Set(model.catalog.historyPolicy.excludedSourceIDs ?? [])
            if enabled { excluded.remove(id) } else { excluded.insert(id) }
            policy.excludedSourceIDs = excluded.sorted { $0.uuidString < $1.uuidString }; model.policy(policy)
        }))
    }
}
@MainActor private struct DownloadSettings: View {
    @ObservedObject var model: AppModel
    var body: some View {
        LVForm {
            Section("local_export") { Text("local_export_help"); NavigationLink("browse", value: AppRoute.folder(ResourceID.importedSource, "")); Button("import_files") { model.importFolder = false; model.importing = true } }
            Section("network_transfers") { NavigationLink("network_transfers") { TransferPanel(workspace: model.network, center: model.network.transfers) } }
        }.scrollContentBackground(.hidden).navigationTitle("settings_downloads")
    }
}
@MainActor private struct StorageSettings: View {
    @ObservedObject var model: AppModel
    @State private var bytes: Int64 = 0
    @State private var deleting = false
    var body: some View {
        LVForm {
            Section("storage") {
                LabeledContent("storage_used", value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                Text(String(format: NSLocalizedString("indexed_count", comment: ""), model.media.count))
                NavigationLink("trash", value: AppRoute.trash)
                Button("empty_trash", role: .destructive) { deleting = true }.disabled(!model.books.contains(where: \.trashed))
                Button("clear_cover_cache") { model.execute { try await model.store?.clearCoverCache() } }
                Button("refresh") { Task { await model.scanSources(); bytes = await model.store?.storageBytes() ?? 0 } }
            }
            if let store = model.store { Section("diagnostics") { NavigationLink("diagnostics") { DiagnosticsView(service: model.diagnostics, store: store) } } }
        }.scrollContentBackground(.hidden).navigationTitle("settings_advanced").task { bytes = await model.store?.storageBytes() ?? 0 }
            .confirmationDialog("delete_confirm", isPresented: $deleting, titleVisibility: .visible) { Button("empty_trash", role: .destructive) { model.batch(.delete, ids: Set(model.media.filter(\.trashed).map(\.id))) }; Button("cancel", role: .cancel) {} }
    }
}
private struct AboutSettings: View {
    var body: some View {
        LVForm { Section("about") { LabeledContent("version", value: LVAppVersion.display); LabeledContent("rules_version", value: "1.14.28.1"); LabeledContent("build_channel", value: Bundle.main.object(forInfoDictionaryKey: "LVBuildChannel") as? String ?? "local"); Text("offline_notice") }; Section("licenses") { Text("license_notice"); Text("network_license_notice"); NavigationLink("playback_license_notice") { PlaybackLicenses() } } }.scrollContentBackground(.hidden).navigationTitle("about")
    }
}
private struct PlaybackLicenses: View {
    @State private var text = ""
    var body: some View {
        ScrollView { Text(verbatim: text).font(.caption.monospaced()).textSelection(.enabled).padding() }
            .navigationTitle("licenses")
            .task {
                text = ["THIRD-PARTY-PLAYBACK", "MobileVLCKit-COPYING"].compactMap { name in
                    Bundle.main.url(forResource: name, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
                }.joined(separator: "\n\n")
            }
    }
}
