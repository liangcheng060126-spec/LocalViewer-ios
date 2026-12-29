import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// Deliberately not Codable/Decodable: no arbitrary input can populate an event.
enum DiagnosticSubsystem: String, Encodable, Sendable { case network, smb, playback, reader, library, backup, privacy }
enum DiagnosticProtocol: String, Encodable, Sendable {
    case none, local, webdav, smb, opds, plex, emby, jellyfin, navidrome, avplayer, vlckit
    init(_ kind: SourceKind) {
        switch kind {
        case .imported, .files: self = .local
        case .webDAV: self = .webdav
        case .smb: self = .smb
        case .opds: self = .opds
        case .plex: self = .plex
        case .emby: self = .emby
        case .jellyfin: self = .jellyfin
        case .navidrome: self = .navidrome
        }
    }
}
enum DiagnosticAction: String, Encodable, Sendable {
    case testConnection, options, propfind, list, stat, read, download, upload, auth, redirect
    case open, fallback, play, seek, importFiles, backupExport, backupRestore, lock
}
enum DiagnosticPhase: String, Encodable, Sendable {
    case validate, connect, tls, auth, redirect, response, parse, decode, storage, commit, complete
}
enum DiagnosticOutcome: String, Encodable, Sendable { case ok, fail, fallback, cancelled }
enum DiagnosticFailureCode: String, Encodable, Sendable {
    case none, unknown, invalidAddress, insecureTransport, authentication, permission, readOnly, identityMismatch
    case approvalRequired, offline, tls, notFound, conflict, rangeUnsupported, changed, malformed, tooLarge, cancelled, server
    case network, timeout, http, missing, range, codec
    case documentUnsupported, documentCorrupt, documentEncrypted, documentEmpty, documentInvalidPath, documentUnavailable
    case backupInvalid, backupPassword, backupAuthentication, backupUnsupported, backupRollback
    init(_ failure: NetworkFailure) { self = Self(rawValue: failure.rawValue) ?? .unknown }
    init(_ failure: PlaybackFailure) { self = Self(rawValue: failure.rawValue) ?? .unknown }
    init(_ failure: DocumentError) {
        switch failure {
        case .unsupported: self = .documentUnsupported
        case .corrupt: self = .documentCorrupt
        case .encrypted: self = .documentEncrypted
        case .empty: self = .documentEmpty
        case .tooLarge: self = .tooLarge
        case .invalidPath: self = .documentInvalidPath
        case .unavailable: self = .documentUnavailable
        case .conflict: self = .conflict
        }
    }
    init(_ failure: BackupFailure) {
        switch failure {
        case .invalid: self = .backupInvalid
        case .tooLarge: self = .tooLarge
        case .password: self = .backupPassword
        case .authentication: self = .backupAuthentication
        case .unsupported: self = .backupUnsupported
        case .conflict: self = .conflict
        case .rollback: self = .backupRollback
        }
    }
}
enum DiagnosticHostClass: String, Encodable, Sendable {
    case none, ipv4Lan, ipv4Loopback, ipv4Public, ipv6, hostname, malformedHost
    // Classification only. Never retain, return, hash or encode the input.
    static func classify(_ host: String?) -> Self {
        guard let host = host, !host.isEmpty else { return .none }
        if host.contains(":") {
            let unbracketed = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
            let address = String(unbracketed.split(separator: "%", maxSplits: 1)[0])
            var bytes = in6_addr()
            return address.withCString { inet_pton(AF_INET6, $0, &bytes) } == 1 ? .ipv6 : .malformedHost
        }
        if host.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }) {
            let pieces = host.split(separator: ".", omittingEmptySubsequences: false)
            guard pieces.count == 4 else { return .malformedHost }
            let values = pieces.compactMap { part -> Int? in
                guard !part.isEmpty, part.count <= 3, part.count == 1 || part.first != "0",
                      let value = Int(part), (0...255).contains(value) else { return nil }
                return value
            }
            guard values.count == 4 else { return .malformedHost }
            if values[0] == 127 { return .ipv4Loopback }
            if values[0] == 10 || (values[0] == 172 && (16...31).contains(values[1])) ||
                (values[0] == 192 && values[1] == 168) || (values[0] == 169 && values[1] == 254) { return .ipv4Lan }
            return .ipv4Public
        }
        guard host.utf8.count <= 253, host.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46
        }) else { return .malformedHost }
        let labels = (host.hasSuffix(".") ? String(host.dropLast()) : host).split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-" }) else { return .malformedHost }
        return .hostname
    }
}
enum DiagnosticSchemeClass: String, Encodable, Sendable { case none, http, https, smb, file, other }
enum DiagnosticPortClass: String, Encodable, Sendable { case none, standard, custom }
enum DiagnosticDetailCode: String, Encodable, Sendable {
    case none, optionsSkipped, propfindDepth1, trailingSlashAdded, preemptiveBasic, basicChallenge, digestChallenge
    case sameOriginRedirect, crossOriginRedirect, crossOriginRedirectBlocked, redirectBlocked
    case atsBlocked, dnsNotFound, connectionRefused, timedOut, tlsFailed, networkUnavailable, localNetworkPermission
    case emptyListing, listingSmall, listingMedium, listingLarge, xmlInvalid, parseInvalid, vlcFallback, systemFallback, codecUnsupported, sharesEnumerated
    static func listing(_ count: Int) -> Self {
        switch count { case ...0: return .emptyListing; case 1...10: return .listingSmall; case 11...100: return .listingMedium; default: return .listingLarge }
    }
}

struct DiagnosticEndpoint: Sendable {
    let hostClass: DiagnosticHostClass
    let schemeClass: DiagnosticSchemeClass
    let portClass: DiagnosticPortClass
    static let none = Self(hostClass: .none, schemeClass: .none, portClass: .none)
    static func classify(_ url: URL?) -> Self {
        guard let url = url else { return .none }
        let scheme = DiagnosticSchemeClass(rawValue: url.scheme?.lowercased() ?? "none") ?? .other
        let standard: Int? = scheme == .http ? 80 : scheme == .https ? 443 : scheme == .smb ? 445 : nil
        return Self(hostClass: DiagnosticHostClass.classify(url.host), schemeClass: scheme,
                    portClass: url.port.map { $0 == standard ? .standard : .custom } ?? (standard == nil ? .none : .standard))
    }
}

// Only the error's type, domain and numeric code are inspected, never its message,
// userInfo, underlying error, URL, failure reason or description.
struct DiagnosticError: Sendable {
    let failureCode: DiagnosticFailureCode
    let httpStatus: Int?
    let osErrorCode: Int?
    let detailCode: DiagnosticDetailCode
    var outcome: DiagnosticOutcome { failureCode == .cancelled ? .cancelled : .fail }
    var phase: DiagnosticPhase {
        if httpStatus != nil { return .response }
        if [.invalidAddress, .insecureTransport, .documentInvalidPath, .backupInvalid, .backupPassword, .backupUnsupported].contains(failureCode) { return .validate }
        if [.documentCorrupt, .documentEmpty, .malformed].contains(failureCode) { return .parse }
        if failureCode == .backupRollback { return .commit }
        switch detailCode {
        case .tlsFailed: return .tls
        case .atsBlocked: return .validate
        case .dnsNotFound, .connectionRefused, .timedOut, .networkUnavailable: return .connect
        default: return failureCode == .authentication ? .auth : .complete
        }
    }
    static func classify(_ error: Error) -> Self {
        var failure: DiagnosticFailureCode = .unknown
        var status: Int?
        var code: Int?
        var detail: DiagnosticDetailCode = .none
        if let error = error as? NetworkFailure { failure = DiagnosticFailureCode(error) }
        else if let error = error as? PlaybackFailure { failure = DiagnosticFailureCode(error) }
        else if let error = error as? DocumentError { failure = DiagnosticFailureCode(error) }
        else if let error = error as? BackupFailure { failure = DiagnosticFailureCode(error) }
        else if let error = error as? MediaServerHttpError { status = (100...599).contains(error.status) ? error.status : nil; failure = .http }
        else if error is CancellationError { failure = .cancelled }
        let numeric = error as NSError
        if numeric.domain == NSURLErrorDomain {
            code = allowedOSCode(numeric.code)
            switch numeric.code {
            case -999: failure = .cancelled
            case -1001: failure = .timeout; detail = .timedOut
            case -1003, -1006: failure = .offline; detail = .dnsNotFound
            case -1004: failure = .offline; detail = .connectionRefused
            case -1022: failure = .insecureTransport; detail = .atsBlocked
            case -1206 ... -1200: failure = .tls; detail = .tlsFailed
            case -1012, -1013: failure = .authentication
            default: failure = .offline; detail = .networkUnavailable
            }
        } else if numeric.domain == NSPOSIXErrorDomain || numeric.domain == NSOSStatusErrorDomain {
            code = allowedOSCode(numeric.code)
            if numeric.domain == NSPOSIXErrorDomain {
                switch code {
                case 1, 13: failure = .permission
                case 2: failure = .notFound
                case 17: failure = .conflict
                case 60, 110: failure = .timeout; detail = .timedOut
                case 61, 111: failure = .offline; detail = .connectionRefused
                default: failure = .offline
                }
            }
        }
        if failure == .codec { detail = .codecUnsupported }
        if failure == .insecureTransport { detail = .atsBlocked }
        if failure == .malformed || failure == .documentCorrupt { detail = .parseInvalid }
        return Self(failureCode: failure, httpStatus: status, osErrorCode: code, detailCode: detail)
    }
    static func allowedOSCode(_ code: Int?) -> Int? {
        guard let code = code else { return nil }
        // Fixed URL/POSIX (Darwin + Linux test fixtures)/OSStatus allowlist.
        let allowed: Set<Int> = [-1, -999, -1000, -1001, -1002, -1003, -1004, -1005, -1006, -1007,
                                 -1008, -1009, -1010, -1011, -1012, -1013, -1014, -1015, -1016, -1017,
                                 -1018, -1019, -1020, -1021, -1022, -1200, -1201, -1202, -1203, -1204, -1205, -1206,
                                 -1100, -1101, -1102, -1103, -50, -108, -128, -25293, -25300, -25308, -34018,
                                 1, 2, 5, 12, 13, 17, 22, 28, 32, 50, 51, 54, 57, 60, 61, 64, 65, 101, 104, 110, 111, 113]
        return allowed.contains(code) ? code : nil
    }
}

struct RuntimeDiagnosticEvent: Encodable, Sendable {
    let seq: Int
    let elapsedMs: Int
    let subsystem: DiagnosticSubsystem
    let protocolKind: DiagnosticProtocol
    let action: DiagnosticAction
    let phase: DiagnosticPhase
    let outcome: DiagnosticOutcome
    let failureCode: DiagnosticFailureCode
    let httpStatus: Int?
    let osErrorCode: Int?
    let hostClass: DiagnosticHostClass
    let schemeClass: DiagnosticSchemeClass
    let portClass: DiagnosticPortClass
    let detailCode: DiagnosticDetailCode
    fileprivate init(seq: Int, elapsedMs: Int, subsystem: DiagnosticSubsystem, protocolKind: DiagnosticProtocol,
                     action: DiagnosticAction, phase: DiagnosticPhase, outcome: DiagnosticOutcome, failureCode: DiagnosticFailureCode,
                     httpStatus: Int?, osErrorCode: Int?, endpoint: DiagnosticEndpoint, detailCode: DiagnosticDetailCode) {
        self.seq = seq; self.elapsedMs = elapsedMs; self.subsystem = subsystem; self.protocolKind = protocolKind
        self.action = action; self.phase = phase; self.outcome = outcome; self.failureCode = failureCode
        self.httpStatus = httpStatus.flatMap { (100...599).contains($0) ? $0 : nil }
        self.osErrorCode = DiagnosticError.allowedOSCode(osErrorCode)
        hostClass = endpoint.hostClass; schemeClass = endpoint.schemeClass; portClass = endpoint.portClass; self.detailCode = detailCode
    }
}

final class RuntimeDiagnostics: @unchecked Sendable {
    static let shared = RuntimeDiagnostics()
    static let capacity = 80
    private let lock = NSLock()
    private let started = DispatchTime.now().uptimeNanoseconds
    private var slots = [RuntimeDiagnosticEvent?](repeating: nil, count: capacity)
    private var next = 0
    private var count = 0
    private var sequence = 0
    func record(subsystem: DiagnosticSubsystem, protocolKind: DiagnosticProtocol = .none, action: DiagnosticAction,
                phase: DiagnosticPhase, outcome: DiagnosticOutcome, failureCode: DiagnosticFailureCode = .none,
                httpStatus: Int? = nil, osErrorCode: Int? = nil, endpoint: DiagnosticEndpoint = .none, detailCode: DiagnosticDetailCode = .none) {
        lock.lock(); defer { lock.unlock() }
        guard sequence < Int.max else { return }
        sequence += 1
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = Int(min(UInt64(Int32.max), (now >= started ? now - started : 0) / 1_000_000))
        slots[next] = RuntimeDiagnosticEvent(seq: sequence, elapsedMs: elapsed, subsystem: subsystem, protocolKind: protocolKind,
                                             action: action, phase: phase, outcome: outcome, failureCode: failureCode,
                                             httpStatus: httpStatus, osErrorCode: osErrorCode, endpoint: endpoint, detailCode: detailCode)
        next = (next + 1) % Self.capacity; count = min(Self.capacity, count + 1)
    }
    func snapshot() -> RuntimeDiagnosticsReport {
        lock.lock(); defer { lock.unlock() }
        let first = (next - count + Self.capacity) % Self.capacity
        return RuntimeDiagnosticsReport(events: (0..<count).compactMap { slots[(first + $0) % Self.capacity] })
    }
    func clear() {
        lock.lock(); defer { lock.unlock() }
        slots = [RuntimeDiagnosticEvent?](repeating: nil, count: Self.capacity); next = 0; count = 0
        // Sequence and launch clock intentionally survive a clear.
    }
}

struct RuntimeDiagnosticsReport: Encodable, Sendable {
    let appVersion = "1.1.3"
    let build = 10
    let events: [RuntimeDiagnosticEvent]
    var eventCount: Int { events.count }
    enum CodingKeys: String, CodingKey { case appVersion = "app_version", build, eventCount = "event_count", events }
    fileprivate init(events: [RuntimeDiagnosticEvent]) { self.events = events }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appVersion, forKey: .appVersion); try container.encode(build, forKey: .build)
        try container.encode(eventCount, forKey: .eventCount); try container.encode(events, forKey: .events)
    }
    func json() throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
    func markdown() throws -> String {
        var text = "## Runtime diagnostics / 运行期诊断\n\nLocalViewer \(appVersion) (\(build)) · \(eventCount)/80\n\n"
        text += "| # | +ms | Subsystem / Protocol | Action / Phase | Result / Failure | HTTP / OS | Host / Scheme / Port | Detail |\n"
        text += "|---|---|---|---|---|---|---|---|\n"
        for event in events {
            text += "| \(event.seq) | \(event.elapsedMs) | \(event.subsystem.rawValue) / \(event.protocolKind.rawValue) | \(event.action.rawValue) / \(event.phase.rawValue) | \(event.outcome.rawValue) / \(event.failureCode.rawValue) | \(event.httpStatus.map(String.init) ?? "—") / \(event.osErrorCode.map(String.init) ?? "—") | \(event.hostClass.rawValue) / \(event.schemeClass.rawValue) / \(event.portClass.rawValue) | \(event.detailCode.rawValue) |\n"
        }
        return text + "\n```json\n" + (try json()) + "\n```\n"
    }
    func markdown(offline: DiagnosticReport) throws -> String { try offline.markdown() + "\n" + markdown() }
}

extension NetworkSource {
    var diagnosticEndpoint: DiagnosticEndpoint { DiagnosticEndpoint.classify(URL(string: address)) }
    func recordDiagnostic(_ action: DiagnosticAction, phase: DiagnosticPhase, outcome: DiagnosticOutcome,
                          failureCode: DiagnosticFailureCode = .none, httpStatus: Int? = nil, osErrorCode: Int? = nil,
                          detailCode: DiagnosticDetailCode = .none) {
        RuntimeDiagnostics.shared.record(subsystem: kind == .smb ? .smb : .network, protocolKind: DiagnosticProtocol(kind),
                                         action: action, phase: phase, outcome: outcome, failureCode: failureCode,
                                         httpStatus: httpStatus, osErrorCode: osErrorCode, endpoint: diagnosticEndpoint, detailCode: detailCode)
    }
    func recordDiagnostic(_ action: DiagnosticAction, failure: DiagnosticError, phase: DiagnosticPhase? = nil,
                          detailCode: DiagnosticDetailCode? = nil) {
        recordDiagnostic(action, phase: phase ?? failure.phase, outcome: failure.outcome, failureCode: failure.failureCode,
                         httpStatus: failure.httpStatus, osErrorCode: failure.osErrorCode, detailCode: detailCode ?? failure.detailCode)
    }
}
