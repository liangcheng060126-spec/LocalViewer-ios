import SwiftUI
import UniformTypeIdentifiers
import UIKit

extension UTType { static let lvbackup = UTType(exportedAs: "moe.tarsin.localviewer.backup", conformingTo: .data) }
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.lvbackup] }
    var bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents, bytes.count <= BackupArchive.maximumBytes else { throw BackupFailure.tooLarge }
        self.bytes = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}
@MainActor struct BackupSettings: View {
    @ObservedObject var model: AppModel
    var initialURL: URL?
    @State private var selection = BackupSelection()
    @State private var encrypt = true
    @State private var password = ""
    @State private var confirmation = ""
    @State private var importPassword = ""
    @State private var fileGeneration = UUID()
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var imported: Data?
    @State private var payload: BackupPayload?
    @State private var working = false
    @State private var message: String?
    @State private var work: Task<Void, Never>?
    var body: some View {
        LVForm {
            Section("backup_export") {
                BackupPartitions(selection: $selection, available: nil)
                Toggle("backup_encrypt", isOn: $encrypt).onChange(of: encrypt) { value in if !value { selection.credentials = false } }
                if encrypt {
                    SecureField("backup_password", text: $password).textContentType(.newPassword)
                    SecureField("backup_password_repeat", text: $confirmation).textContentType(.newPassword)
                    Text("backup_password_help").font(.footnote)
                }
                Toggle("backup_credentials", isOn: $selection.credentials).disabled(!encrypt || !selection.sources)
                LVPrimaryPillButton(title: "backup_export", icon: "square.and.arrow.up") { export() }.disabled(working || model.busy)
            }
            Section("backup_restore") {
                Button("backup_choose") { importPassword = ""; payload = nil; importing = true }.disabled(working || model.busy)
                if imported != nil {
                    SecureField("backup_password", text: $importPassword).textContentType(.password)
                    Button("backup_validate") { validate() }.disabled(working)
                }
                if let payload = payload { RestorePreview(model: model, payload: payload, completed: { self.payload = nil; imported = nil; message = "backup_restored" }).id(fileGeneration) }
            }
            Section { Text("backup_scope_help").font(.footnote); Text("backup_android_boundary").font(.footnote) }
            if working { ProgressView("loading") }
        }.navigationTitle("backup_title")
            .sheet(isPresented: $importing) { BackupPicker { url in importing = false; if let url = url { read(url) } } }
            .fileExporter(isPresented: $exporting, document: document, contentType: .lvbackup, defaultFilename: "LocalViewer-backup") { result in
                document = nil
                if case .failure = result { message = "backup_failed" }
            }
            .lvAlert("backup_title", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("ok") { message = nil } } message: { Text(LocalizedStringKey(message ?? "backup_failed")) }
            .task { if let initialURL = initialURL { read(initialURL) } }
            .onChange(of: selection.sources) { value in if !value { selection.credentials = false } }
            .onDisappear { work?.cancel(); fileGeneration = UUID(); password = ""; confirmation = ""; importPassword = ""; imported = nil; payload = nil; document = nil; working = false }
    }
    private func read(_ url: URL) {
        guard !working else { return }
        importPassword = ""; payload = nil; imported = nil; working = true
        let generation = UUID(); fileGeneration = generation
        work = Task { @MainActor in
            do {
                let bytes = try await Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    return try BackupArchive.read(url)
                }.value
                guard !Task.isCancelled, fileGeneration == generation else { return }
                imported = bytes; working = false; work = nil
                if bytes.dropFirst(8).first == 0 { validate() }
            } catch {
                guard !Task.isCancelled, fileGeneration == generation else { return }
                working = false; work = nil; message = "backup_failed"
            }
        }
    }
    private func validate() {
        guard let bytes = imported, !working else { return }
        let secret = importPassword; importPassword = ""; working = true
        let generation = fileGeneration
        work = Task { @MainActor in
            defer { if fileGeneration == generation { working = false; work = nil } }
            do {
                let value = try await Task.detached(priority: .userInitiated) { try BackupArchive.decode(bytes, password: secret.isEmpty ? nil : secret) }.value
                guard !Task.isCancelled, fileGeneration == generation else { return }; payload = value
            } catch {
                let diagnostic = DiagnosticError.classify(error)
                RuntimeDiagnostics.shared.record(subsystem: .backup, protocolKind: .local, action: .backupRestore, phase: .validate,
                                                 outcome: diagnostic.outcome, failureCode: diagnostic.failureCode)
                if !Task.isCancelled, fileGeneration == generation { payload = nil; message = "backup_invalid" }
            }
        }
    }
    private func export() {
        guard !working else { return }
        if encrypt, password != confirmation { message = "backup_password_mismatch"; return }
        let secret = encrypt ? password : nil; password = ""; confirmation = ""; working = true
        work = Task { @MainActor in
            defer { working = false; work = nil }
            do {
                let bytes = try await BackupService.export(model, selection: selection, password: secret)
                guard !Task.isCancelled else { return }; document = BackupDocument(bytes); exporting = true
            } catch { if !Task.isCancelled { message = "backup_failed" } }
        }
    }
}
struct BackupPartitions: View {
    @Binding var selection: BackupSelection
    let available: BackupSelection?
    var body: some View {
        Group {
            Toggle("backup_settings", isOn: $selection.settings).disabled(available?.settings == false)
            Toggle("backup_library", isOn: $selection.library).disabled(available?.library == false)
            Toggle("backup_history", isOn: $selection.history).disabled(available?.history == false)
            Toggle("backup_progress", isOn: $selection.progress).disabled(available?.progress == false)
            Toggle("backup_favorites", isOn: $selection.favorites).disabled(available?.favorites == false)
            Toggle("backup_sources", isOn: $selection.sources).disabled(available?.sources == false)
            Toggle("backup_music", isOn: $selection.music).disabled(available?.music == false)
        }
    }
}
struct BackupPicker: UIViewControllerRepresentable {
    let completion: (URL?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.lvbackup, .data], asCopy: true)
        picker.allowsMultipleSelection = false; picker.delegate = context.coordinator; return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: (URL?) -> Void
        init(_ completion: @escaping (URL?) -> Void) { self.completion = completion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { completion(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion(nil) }
    }
}
