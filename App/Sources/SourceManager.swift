import SwiftUI
import UIKit

@MainActor struct NetworkSourceManager: View {
    @ObservedObject var workspace: NetworkWorkspace
    @State private var editing: NetworkSource?
    @Environment(\.themeTokens) private var theme
    @State private var removing: NetworkSource?
    @State private var adding = false
    var body: some View {
        LVList {
            ForEach(workspace.sources) { source in
                HStack {
                    NavigationLink { RemoteCatalogView(workspace: workspace, sourceID: source.id) } label: {
                        VStack(alignment: .leading) { Text(source.name); Text(LocalizedStringKey("network_kind_" + source.kind.rawValue)).font(.caption).foregroundColor(theme.onSurfaceVariant) }
                    }
                    Button { editing = source } label: { Image(systemName: "pencil") }.buttonStyle(.borderless).accessibilityLabel(Text("network_edit_source"))
                }.swipeActions { Button("remove_source", role: .destructive) { removing = source } }
            }
            Button("network_add_source") { adding = true }
            NavigationLink("network_transfers") { TransferPanel(workspace: workspace, center: workspace.transfers) }
            Text("network_credentials_help").font(.footnote).foregroundColor(theme.onSurfaceVariant)
        }.navigationTitle("network_sources")
            .lvDialog(isPresented: $adding) { if let model = workspace.model { NetworkSourceChooser(model: model, includeSMB: true) } }
            .lvDialog(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), kind: .network) { if let source = editing { SourceEditor(workspace: workspace, source: source) } }
            .lvConfirmationDialog("remove_source_confirm", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                Button("remove_source", role: .destructive) { if let source = removing { Task { do { try await workspace.remove(source.id) } catch { workspace.failure = HTTPTransport.failure(error) } } }; removing = nil }
                Button("cancel", role: .cancel) {}
            }
            .lvAlert("error_title", isPresented: Binding(get: { workspace.failure != nil }, set: { if !$0 { workspace.failure = nil } })) {
                Button("ok", role: .cancel) { workspace.failure = nil }
            } message: { Text(LocalizedStringKey(workspace.failure?.key ?? "error_unavailable")) }
    }
}

@MainActor struct SourceEditor: View {
    @ObservedObject var workspace: NetworkWorkspace
    @State private var source: NetworkSource
    @State private var credential = SourceCredentials()
    @State private var busy = false
    @State private var status: String?
    @State private var statusCode: Int?
    @State private var statusFailed = false
    @State private var diagnosticsCopied = false
    @State private var alternate = ""
    @State private var approvingAlternate = false
    @State private var rebinding = false
    @State private var pin: ServerLogin.PlexPIN?
    @State private var servers: [ServerLogin.PlexServer] = []
    @StateObject private var discovery = LocalServerDiscovery()
    @Environment(\.lvDismiss) private var dismiss
    @Environment(\.themeTokens) private var theme
    @State private var host = ""
    @State private var port = "445"
    @State private var sharePath = ""
    @State private var anonymous = false
    @State private var originalUsername = ""
    private let original: NetworkSource
    init(workspace: NetworkWorkspace, source: NetworkSource) { self.workspace = workspace; _source = State(initialValue: source); original = source }
    private var existing: Bool { workspace.sources.contains { $0.id == original.id } }
    private var savesNew: Bool {
        let userChanged = [.emby, .jellyfin].contains(source.kind) ? credential.username.caseInsensitiveCompare(originalUsername) != .orderedSame : credential.username != originalUsername
        return existing && [.opds, .emby, .jellyfin, .navidrome].contains(source.kind) && (source.address != original.address || userChanged)
    }
    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 360
        VStack(alignment: .leading, spacing: 0) {
            Text(LocalizedStringKey(SourceUIRules.title(source.kind, editing: existing)))
                .font(.system(size: 24)).foregroundColor(theme.onSurface).padding(.bottom, compact ? 8 : 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    field("network_source_name", text: $source.name)
                    if source.kind == .smb {
                        field("network_smb_host", text: $host)
                        field("network_smb_port", text: $port, keyboard: .numberPad)
                        unsupportedAlternate
                        field("network_smb_share_path", text: $sharePath)
                        Text("network_smb_share_path_help").font(.system(size: 12)).foregroundColor(theme.onSurfaceVariant)
                    } else if source.kind != .plex {
                        field(source.kind == .opds ? "network_opds_url" : "network_address", text: $source.address, keyboard: .URL)
                        if source.kind != .opds { alternateFields }
                        if source.kind == .webDAV { field("network_path_prefix", text: $source.subpath) }
                        Toggle("network_allow_http", isOn: $source.allowHTTP)
                        Text("network_http_help").font(.system(size: 12)).foregroundColor(theme.onSurfaceVariant)
                        if [.emby, .jellyfin, .navidrome].contains(source.kind) {
                            Text(source.kind == .navidrome ? "network_navidrome_ports" : "network_fin_ports").font(.system(size: 12)).foregroundColor(theme.onSurfaceVariant)
                        }
                    }
                    if [.smb, .webDAV, .opds].contains(source.kind) {
                        Toggle(source.kind == .smb ? "network_anonymous_login" : "network_anonymous", isOn: $anonymous)
                    }
                    if source.kind != .plex, !anonymous {
                        field("network_username", text: $credential.username)
                        SecureField("network_password", text: $credential.password).textContentType(.password).modifier(LVOutlinedField())
                        if source.kind == .smb { field("network_smb_domain", text: $source.domain) }
                    }
                    if [.emby, .jellyfin, .navidrome].contains(source.kind) {
                        Toggle("network_test", isOn: .constant(true)).disabled(true)
                        Text("network_test_required_ios").font(.system(size: 12)).foregroundColor(theme.onSurfaceVariant)
                    }
                    if source.kind == .plex { plexSection }
                    DisclosureGroup("network_more_settings") {
                        VStack(alignment: .leading, spacing: 8) {
                            if [.plex, .emby, .jellyfin].contains(source.kind) {
                                SecureField("network_token", text: $credential.token).textInputAutocapitalization(.never).modifier(LVOutlinedField())
                            }
                            if source.kind == .plex {
                                field("network_address", text: $source.address, keyboard: .URL)
                                Toggle("network_allow_http", isOn: $source.allowHTTP)
                                Text("network_http_help").font(.system(size: 12))
                                alternateFields
                            }
                            if source.kind == .smb {
                                Toggle("network_smb_encrypted", isOn: $source.encryptedSMB)
                                Button("network_discover_smb") { discovery.start() }
                                ForEach(Array(discovery.endpoints.enumerated()), id: \.offset) { _, endpoint in
                                    Button(String(describing: endpoint)) { perform {
                                        let address = try await discovery.resolve(endpoint)
                                        guard let parts = URLComponents(string: address), let value = parts.host else { throw NetworkFailure.invalidAddress }
                                        host = value; port = String(parts.port ?? 445); discovery.stop()
                                    } }
                                }
                                if discovery.denied { Text("network_local_permission_help").font(.system(size: 12)) }
                            }
                            if !source.catalogReadOnly {
                                Toggle("network_allow_writes", isOn: $source.allowWrites)
                                Text("network_write_help").font(.system(size: 12))
                            }
                            Stepper("\(NSLocalizedString("network_concurrency", comment: "")): \(source.concurrency)", value: $source.concurrency, in: 1...8)
                            if source.serverID != nil { Button("network_rebind_identity") { rebinding = true } }
                            Text("network_credentials_help").font(.system(size: 12))
                        }.padding(.vertical, 8)
                    }
                    if compact { connectionStatus }
                }.foregroundColor(theme.onSurface)
            }.scrollDismissesKeyboard(.interactively).frame(minHeight: 0).disabled(busy)
            if !compact { connectionStatus }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { editorActions }
                VStack(alignment: .trailing, spacing: 12) { editorActions }
            }.font(.system(size: 14, weight: .medium)).lineLimit(2).frame(maxWidth: .infinity, alignment: .trailing).padding(.top, compact ? 4 : 24)
        }.padding(.horizontal, 24).padding(.vertical, compact ? 8 : 24)
        }
            .task {
                if source.kind == .smb {
                    let parts = URLComponents(string: source.address)
                    host = parts?.host ?? ""; port = String(parts?.port ?? 445)
                    sharePath = [source.share, source.subpath].filter { !$0.isEmpty }.joined(separator: "/")
                }
                if existing {
                    do {
                        credential = try workspace.credentials.load(source.id); originalUsername = credential.username
                        alternate = source.alternate?.address ?? ""
                        anonymous = [.smb, .webDAV, .opds].contains(source.kind) && (credential.username.isEmpty || (source.kind == .smb && credential.username.lowercased() == "guest"))
                    } catch { status = NetworkFailure.authentication.key }
                }
            }
            .onDisappear { discovery.stop() }
            .lvConfirmationDialog("network_alternate_confirm", isPresented: $approvingAlternate, titleVisibility: .visible) {
                Button("network_approve_alternate") { perform { try await workspace.approveAlternate(source.id, address: alternate); status = "network_test_pass" } }
                Button("cancel", role: .cancel) {}
            }
            .lvConfirmationDialog("network_rebind_confirm", isPresented: $rebinding, titleVisibility: .visible) {
                Button("network_rebind_identity") { source.serverID = nil; source.userID = nil; source.alternate = nil; status = nil }
                Button("cancel", role: .cancel) {}
            }
    }
    @ViewBuilder private var connectionStatus: some View {
        if let status = status {
            let message = statusCode.map { "\(NSLocalizedString(status, comment: "")) (HTTP \($0))" } ?? NSLocalizedString(status, comment: "")
            Text(verbatim: message).font(.system(size: 14)).foregroundColor(theme.snackbarMessage)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.snackbarContainer, in: RoundedRectangle(cornerRadius: 4)).padding(.top, 8)
            if statusFailed {
                Button("runtime_diagnostics_copy") {
                    guard UIApplication.shared.applicationState == .active,
                          let text = try? RuntimeDiagnostics.shared.snapshot().markdown() else { return }
                    UIPasteboard.general.string = text; diagnosticsCopied = true
                }.font(.system(size: 14)).foregroundColor(theme.primary).frame(minHeight: 44)
                if diagnosticsCopied { Text("copied").font(.caption).foregroundColor(theme.onSurfaceVariant) }
            }
        }
        if busy { ProgressView().padding(.top, 8) }
    }
    @ViewBuilder private var editorActions: some View {
        Button("cancel") { dismiss() }.disabled(busy).frame(minHeight: 48)
        Button("network_test") { perform { try await test() } }.disabled(busy).frame(minHeight: 48)
        Button(LocalizedStringKey(savesNew ? "network_save_new" : "save")) {
            perform {
                if savesNew { source.id = UUID(); source.serverID = nil; source.userID = nil; source.alternate = nil }
                try await test(); try await workspace.save(source, credential: credential); dismiss()
            }
        }.disabled(busy).frame(minHeight: 48)
    }
    private func field(_ key: String, text: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        TextField(LocalizedStringKey(key), text: text).keyboardType(keyboard).textInputAutocapitalization(.never)
            .autocorrectionDisabled().modifier(LVOutlinedField())
    }
    private var unsupportedAlternate: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("network_alternate_address").font(.system(size: 16))
            Text("network_alternate_unavailable").font(.system(size: 12)).foregroundColor(theme.onSurfaceVariant)
        }.padding(.vertical, 8)
    }
    @ViewBuilder private var alternateFields: some View {
        if [.plex, .emby, .jellyfin, .navidrome].contains(source.kind) {
            if existing {
                field("network_alternate_address", text: $alternate, keyboard: .URL)
                Text("network_alternate_help").font(.system(size: 12)).foregroundColor(theme.onSurfaceVariant)
                Button("network_approve_alternate") { approvingAlternate = true }.disabled(alternate.isEmpty)
            } else { Text("network_alternate_after_save").font(.system(size: 12)).foregroundColor(theme.onSurfaceVariant) }
        } else { unsupportedAlternate }
    }
    private var plexSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("network_plex_login").font(.system(size: 16))
            Button("network_plex_pin") { perform { pin = try await ServerLogin.plexPIN(id: source.id) } }
            if let pin = pin {
                Text(pin.code).font(.title.monospaced()).textSelection(.enabled)
                Link("network_plex_link", destination: URL(string: "https://plex.tv/link")!)
                Button("network_plex_check") { perform {
                    credential.token = try await ServerLogin.plexToken(pin: pin, id: source.id)
                    servers = try await ServerLogin.plexServers(token: credential.token, id: source.id)
                } }
            }
            Text("network_plex_home_unavailable").font(.system(size: 12)).foregroundColor(theme.onSurfaceVariant)
            ForEach(servers) { server in
                Button(server.name + " · " + server.address) {
                    source.address = server.address; credential.token = server.token; source.serverID = String(server.id.split(separator: "|").first ?? "")
                }
            }
        }
    }
    private func test() async throws {
        do { try await testImpl() }
        catch {
            source.recordDiagnostic(.testConnection, failure: DiagnosticError.classify(error))
            throw error
        }
    }
    private func testImpl() async throws {
        if source.kind == .smb { source = try SourceUIRules.smb(host: host, port: port, path: sharePath, source: source) }
        else if source.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { source.name = URL(string: source.address)?.host ?? "" }
        if anonymous { credential.username = ""; credential.password = ""; source.domain = "" }
        _ = try source.validated()
        source.recordDiagnostic(.testConnection, phase: .validate, outcome: .ok)
        if [.emby, .jellyfin].contains(source.kind), !credential.password.isEmpty {
            let login = try await ServerLogin.fin(source: source, credentials: credential)
            credential.token = login.token; source.userID = login.userID; source.serverID = login.serverID
        } else if [.emby, .jellyfin].contains(source.kind) {
            let transport = HTTPTransport(source: source, credentials: credential)
            let target = try NetworkPolicy.child("Users/Me", base: source.baseURL)
            let response = try await transport.send(transport.request(target))
            guard let userID = try ServerCatalogParser.object(response.data)["Id"] as? String else { throw NetworkFailure.authentication }
            source.userID = userID
        }
        let provider: any RemoteProvider = source.kind == .smb ? SMBProvider(source: source, credentials: credential) : HTTPRemoteProvider(source: source, credentials: credential)
        do { let identity = try await provider.test(); source.serverID = identity ?? source.serverID; await provider.close(); status = "network_test_pass" }
        catch { await provider.close(); throw error }
    }
    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }; busy = true; status = nil; statusCode = nil; statusFailed = false; diagnosticsCopied = false
        Task {
            defer { busy = false }
            do { try await operation() }
            catch let error as MediaServerHttpError { status = NetworkFailure.http(error.status).key; statusCode = error.status; statusFailed = true }
            catch { status = HTTPTransport.failure(error).key; statusFailed = true }
        }
    }
}

private struct LVOutlinedField: ViewModifier {
    @Environment(\.themeTokens) private var theme
    func body(content: Content) -> some View {
        content.padding(.horizontal, 16).frame(minHeight: 56).foregroundColor(theme.onSurface)
            .background(RoundedRectangle(cornerRadius: 4).strokeBorder(theme.outline, lineWidth: 1))
    }
}
