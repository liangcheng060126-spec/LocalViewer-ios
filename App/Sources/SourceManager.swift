import SwiftUI

@MainActor struct NetworkSourceManager: View {
    @ObservedObject var workspace: NetworkWorkspace
    @State private var editing: NetworkSource?
    @State private var removing: NetworkSource?
    @State private var adding = false
    var body: some View {
        LVList {
            ForEach(workspace.sources) { source in
                HStack {
                    NavigationLink { RemoteCatalogView(workspace: workspace, sourceID: source.id) } label: {
                        VStack(alignment: .leading) { Text(source.name); Text(LocalizedStringKey("network_kind_" + source.kind.rawValue)).font(.caption).foregroundColor(.secondary) }
                    }
                    Button { editing = source } label: { Image(systemName: "pencil") }.buttonStyle(.borderless).accessibilityLabel(Text("network_edit_source"))
                }.swipeActions { Button("remove_source", role: .destructive) { removing = source } }
            }
            Button("network_add_source") { adding = true }
            NavigationLink("network_transfers") { TransferPanel(workspace: workspace, center: workspace.transfers) }
            Text("network_credentials_help").font(.footnote).foregroundColor(.secondary)
        }.navigationTitle("network_sources")
            .sheet(isPresented: $adding) { NavigationStack { SourceEditor(workspace: workspace, source: NetworkSource()) } }
            .sheet(item: $editing) { source in NavigationStack { SourceEditor(workspace: workspace, source: source) } }
            .confirmationDialog("remove_source_confirm", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                Button("remove_source", role: .destructive) { if let source = removing { Task { do { try await workspace.remove(source.id) } catch { workspace.failure = HTTPTransport.failure(error) } } }; removing = nil }
                Button("cancel", role: .cancel) {}
            }
            .alert("error_title", isPresented: Binding(get: { workspace.failure != nil }, set: { if !$0 { workspace.failure = nil } })) {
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
    @State private var alternate = ""
    @State private var approvingAlternate = false
    @State private var rebinding = false
    @State private var pin: ServerLogin.PlexPIN?
    @State private var servers: [ServerLogin.PlexServer] = []
    @StateObject private var discovery = LocalServerDiscovery()
    @Environment(\.dismiss) private var dismiss
    init(workspace: NetworkWorkspace, source: NetworkSource) { self.workspace = workspace; _source = State(initialValue: source) }
    var body: some View {
        LVForm {
            Section("network_source_details") {
                TextField("network_source_name", text: $source.name)
                Picker("network_protocol", selection: $source.kind) {
                    ForEach([SourceKind.webDAV, .smb, .opds, .plex, .emby, .jellyfin, .navidrome], id: \.rawValue) { Text(LocalizedStringKey("network_kind_" + $0.rawValue)).tag($0) }
                }.disabled(workspace.sources.contains { $0.id == source.id })
                TextField("network_address", text: $source.address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("network_allow_http", isOn: $source.allowHTTP)
                Text("network_http_help").font(.footnote).foregroundColor(.secondary)
            }
            Section("network_credentials") {
                TextField("network_username", text: $credential.username).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("network_password", text: $credential.password).textContentType(.password)
                if [.plex, .emby, .jellyfin].contains(source.kind) { SecureField("network_token", text: $credential.token).textInputAutocapitalization(.never) }
                Text("network_credentials_help").font(.footnote)
            }
            if source.kind == .smb { smbSection }
            if !source.catalogReadOnly {
                Section("network_write_access") { Toggle("network_allow_writes", isOn: $source.allowWrites); Text("network_write_help").font(.footnote) }
            }
            Section("network_concurrency") { Stepper("\(source.concurrency)", value: $source.concurrency, in: 1...8); Text("network_concurrency_help").font(.footnote) }
            if source.kind == .plex { plexSection }
            Section("network_connection_test") {
                Button("network_test") { perform { try await test() } }
                if source.serverID != nil { Button("network_rebind_identity") { rebinding = true } }
                if let status = status { Text(LocalizedStringKey(status)).foregroundColor(status == "network_test_pass" ? .green : .secondary) }
                if busy { ProgressView() }
            }
            if [.plex, .emby, .jellyfin, .navidrome].contains(source.kind), workspace.sources.contains(where: { $0.id == source.id }) {
                Section("network_alternate") {
                    TextField("network_alternate_address", text: $alternate).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("network_alternate_help").font(.footnote)
                    Button("network_approve_alternate") { approvingAlternate = true }.disabled(alternate.isEmpty)
                }
            }
        }.disabled(busy).navigationTitle("network_edit_source")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("save") { perform { try await test(); try await workspace.save(source, credential: credential); dismiss() } } }
            }
            .task {
                if workspace.sources.contains(where: { $0.id == source.id }) {
                    do { credential = try workspace.credentials.load(source.id); alternate = source.alternate?.address ?? "" }
                    catch { status = NetworkFailure.authentication.key }
                }
            }
            .onDisappear { discovery.stop() }
            .confirmationDialog("network_alternate_confirm", isPresented: $approvingAlternate, titleVisibility: .visible) {
                Button("network_approve_alternate") { perform { try await workspace.approveAlternate(source.id, address: alternate); status = "network_test_pass" } }; Button("cancel", role: .cancel) {}
            }
            .confirmationDialog("network_rebind_confirm", isPresented: $rebinding, titleVisibility: .visible) {
                Button("network_rebind_identity") { source.serverID = nil; source.userID = nil; source.alternate = nil; status = nil }
                Button("cancel", role: .cancel) {}
            }
    }
    private var smbSection: some View {
        Section("network_smb_settings") {
            TextField("network_smb_share", text: $source.share).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("network_smb_subpath", text: $source.subpath).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("network_smb_domain", text: $source.domain).textInputAutocapitalization(.never).autocorrectionDisabled()
            Toggle("network_smb_encrypted", isOn: $source.encryptedSMB)
            Button("network_discover_smb") { discovery.start() }
            ForEach(Array(discovery.endpoints.enumerated()), id: \.offset) { _, endpoint in
                Button(String(describing: endpoint)) { perform { source.address = try await discovery.resolve(endpoint); discovery.stop() } }
            }
            if discovery.denied { Text("network_local_permission_help").font(.footnote) }
            Text("network_smb_help").font(.footnote)
        }
    }
    private var plexSection: some View {
        Section("network_plex_login") {
            Button("network_plex_pin") { perform { pin = try await ServerLogin.plexPIN(id: source.id) } }
            if let pin = pin {
                Text(pin.code).font(.title.monospaced()).textSelection(.enabled)
                Link("network_plex_link", destination: URL(string: "https://plex.tv/link")!)
                Button("network_plex_check") { perform {
                    credential.token = try await ServerLogin.plexToken(pin: pin, id: source.id)
                    servers = try await ServerLogin.plexServers(token: credential.token, id: source.id)
                } }
            }
            ForEach(servers) { server in
                Button(server.name + " · " + server.address) {
                    source.address = server.address; credential.token = server.token; source.serverID = String(server.id.split(separator: "|").first ?? "")
                }
            }
        }
    }
    private func test() async throws {
        _ = try source.validated()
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
        guard !busy else { return }; busy = true; status = nil
        Task { defer { busy = false }; do { try await operation() } catch { status = HTTPTransport.failure(error).key } }
    }
}
