import Foundation

enum NetworkFailure: String, Error, Codable, CaseIterable {
    case invalidAddress, insecureTransport, authentication, permission, readOnly, identityMismatch
    case approvalRequired, offline, tls, notFound, conflict, rangeUnsupported, changed, malformed, tooLarge, cancelled, server
    var key: String { "network_error_" + rawValue }
    static func http(_ status: Int) -> Self {
        switch status { case 401: return .authentication; case 403: return .permission; case 404: return .notFound
        case 409, 412: return .conflict; case 416: return .changed; default: return .server }
    }
}

struct NetworkSource: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var kind: SourceKind = .webDAV
    var address = ""
    var share = ""
    var subpath = ""
    var domain = ""
    var encryptedSMB = false
    var allowHTTP = false
    var allowWrites = false
    var concurrency = 2
    var revision = 1
    // Opaque credential generation; account names and authentication material live only in Keychain.
    var accountReference = UUID()
    var serverID: String?
    var userID: String?
    var alternate: AlternateApproval?
    var catalogReadOnly: Bool { ![SourceKind.webDAV, .smb].contains(kind) }
    var baseURL: URL {
        get throws {
            guard let url = URL(string: address) else { throw NetworkFailure.invalidAddress }
            try NetworkPolicy.validate(url, allowHTTP: allowHTTP, smb: kind == .smb)
            guard url.query == nil, url.fragment == nil else { throw NetworkFailure.invalidAddress }
            if kind == .webDAV, !subpath.isEmpty { return try NetworkPolicy.child(ResourceLocation.normalized(subpath), base: url) }
            return url
        }
    }
    func validated() throws -> Self {
        let url = try baseURL
        if kind == .smb, !url.path.isEmpty, url.path != "/" { throw NetworkFailure.invalidAddress }
        guard [.webDAV, .smb, .opds, .plex, .emby, .jellyfin, .navidrome].contains(kind),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf8.count <= 256,
              address.utf8.count <= 4096, (1...8).contains(concurrency), revision > 0,
              !share.contains("/"), !share.contains("\\"), !share.contains("\0") else { throw NetworkFailure.invalidAddress }
        _ = try ResourceLocation.normalized(subpath)
        return self
    }
    func require(_ capability: SourceCapabilities, granted: SourceCapabilities) throws {
        let writes: SourceCapabilities = [.upload, .rename, .trash, .restore, .delete]
        guard granted.contains(capability) else { throw NetworkFailure.readOnly }
        if !capability.intersection(writes).isEmpty, catalogReadOnly || !allowWrites { throw NetworkFailure.readOnly }
    }
    func sharesCredentialScope(with other: NetworkSource) -> Bool {
        id == other.id && kind == other.kind && address == other.address &&
        accountReference == other.accountReference && serverID == other.serverID && userID == other.userID &&
        share == other.share && subpath == other.subpath && domain == other.domain
    }
}

struct AlternateApproval: Codable, Equatable {
    let sourceID: UUID
    let primary: String
    let address: String
    let accountReference: UUID
    let serverID: String
    let revision: Int
    func permits(_ source: NetworkSource, observedID: String) -> Bool {
        sourceID == source.id && primary == source.address && accountReference == source.accountReference &&
        revision == source.revision && serverID == source.serverID && serverID == observedID && !serverID.isEmpty
    }
}

enum NetworkPolicy {
    static func validate(_ url: URL, allowHTTP: Bool, smb: Bool = false) throws {
        guard let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              !url.absoluteString.contains("\0"), let scheme = url.scheme?.lowercased(),
              (smb ? scheme == "smb" : ["http", "https"].contains(scheme)) else { throw NetworkFailure.invalidAddress }
        if scheme == "http", !allowHTTP { throw NetworkFailure.insecureTransport }
        if let port = url.port, !(1...65535).contains(port) { throw NetworkFailure.invalidAddress }
    }
    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        func port(_ url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80) }
        return a.scheme?.lowercased() == b.scheme?.lowercased() && a.host?.lowercased() == b.host?.lowercased() && port(a) == port(b)
    }
    static func authenticationScope(_ url: URL, base: URL) -> Bool {
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        return sameOrigin(url, base) && (url.path == base.path || url.path.hasPrefix(prefix))
    }
    static let secretQuery = Set(["x-plex-token", "api_key", "access_token", "token", "authorization", "password", "p", "u", "t", "s"])
    static func redirect(from: URL, to: URL, headers: [String: String], allowHTTP: Bool, hops: Int, scope: URL? = nil) throws -> (URL, [String: String]) {
        guard hops < 8 else { throw NetworkFailure.malformed }
        try validate(to, allowHTTP: allowHTTP)
        if from.scheme?.lowercased() == "https", to.scheme?.lowercased() == "http" { throw NetworkFailure.insecureTransport }
        let withinScope = scope.map { authenticationScope(to, base: $0) } ?? true
        if sameOrigin(from, to), withinScope { return (to, headers) }
        // Rebuild from an allowlist; never forward unknown service-specific credential headers.
        let safe = Set(["accept", "accept-encoding", "range", "if-range", "if-match", "user-agent"])
        let stripped = headers.filter { safe.contains($0.key.lowercased()) }
        guard var parts = URLComponents(url: to, resolvingAgainstBaseURL: true) else { throw NetworkFailure.invalidAddress }
        parts.queryItems = parts.queryItems?.filter { !secretQuery.contains($0.name.lowercased()) }
        if parts.queryItems?.isEmpty == true { parts.queryItems = nil }
        guard let target = parts.url else { throw NetworkFailure.invalidAddress }
        return (target, stripped)
    }
    static func child(_ path: String, base: URL) throws -> URL {
        let normalized = try ResourceLocation.normalized(path)
        var url = base
        for part in normalized.split(separator: "/") { url.appendPathComponent(String(part)) }
        return url
    }
    static func relative(_ href: String, base: URL) throws -> String {
        guard let url = URL(string: href, relativeTo: base)?.absoluteURL, sameOrigin(url, base),
              url.query == nil, url.fragment == nil else { throw NetworkFailure.invalidAddress }
        // Reject double-encoded traversal, encoded path separators and control characters.
        let encoded = URLComponents(url: url, resolvingAgainstBaseURL: true)?.percentEncodedPath.lowercased() ?? ""
        guard !encoded.contains("%25"), !encoded.contains("%2f"), !encoded.contains("%5c"), !encoded.contains("%00"),
              !encoded.contains("%2e") else { throw NetworkFailure.invalidAddress }
        let root = base.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard root.isEmpty || path == root || path.hasPrefix(root + "/") else { throw NetworkFailure.invalidAddress }
        return try ResourceLocation.normalized(root.isEmpty ? path : String(path.dropFirst(root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }
}
