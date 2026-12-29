import Foundation

// One delegate per request prevents a redirected request from inheriting another origin's credentials.
private final class HTTPRequestDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let base: URL
    private let protocolKind: DiagnosticProtocol
    private let credentials: SourceCredentials
    private let allowHTTP: Bool
    private let progress: (@Sendable (Int64, Int64) -> Void)?
    private var hops = 0 // URLSession serial delegate queue owns this state.
    private let denialLock = NSLock()
    private var denial: NetworkFailure?
    var redirectFailure: NetworkFailure? { denialLock.lock(); defer { denialLock.unlock() }; return denial }
    private func deny(_ error: NetworkFailure) { denialLock.lock(); denial = error; denialLock.unlock() }
    init(base: URL, protocolKind: DiagnosticProtocol, credentials: SourceCredentials, allowHTTP: Bool, progress: (@Sendable (Int64, Int64) -> Void)? = nil) {
        self.base = base; self.protocolKind = protocolKind; self.credentials = credentials; self.allowHTTP = allowHTTP; self.progress = progress
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let from = response.url, let to = request.url else { deny(.malformed); completionHandler(nil); return }
        do {
            // Never replay mutating requests to a redirected server; allow safe WebDAV collection redirects on the same origin.
            let method = (task.originalRequest?.httpMethod ?? "GET").uppercased()
            let sameOrigin = NetworkPolicy.sameOrigin(from, to)
            guard ["GET", "HEAD"].contains(method) || (sameOrigin && ["OPTIONS", "PROPFIND"].contains(method)) else { throw NetworkFailure.permission }
            let (target, headers) = try NetworkPolicy.redirect(from: from, to: to, headers: request.allHTTPHeaderFields ?? [:], allowHTTP: allowHTTP, hops: hops, scope: base)
            hops += 1
            var next = URLRequest(url: target)
            next.httpMethod = sameOrigin ? method : request.httpMethod
            next.allHTTPHeaderFields = headers
            if sameOrigin && method == "PROPFIND" { next.httpBody = task.originalRequest?.httpBody }
            RuntimeDiagnostics.shared.record(subsystem: .network, protocolKind: protocolKind, action: .redirect, phase: .redirect, outcome: .ok,
                                             httpStatus: response.statusCode, endpoint: .classify(to), detailCode: sameOrigin ? .sameOriginRedirect : .crossOriginRedirect)
            completionHandler(next)
        } catch {
            let failure = DiagnosticError.classify(error)
            RuntimeDiagnostics.shared.record(subsystem: .network, protocolKind: protocolKind, action: .redirect, phase: .redirect,
                                             outcome: failure.outcome, failureCode: failure.failureCode, httpStatus: response.statusCode,
                                             endpoint: .classify(to), detailCode: NetworkPolicy.sameOrigin(from, to) ? .redirectBlocked : .crossOriginRedirectBlocked)
            deny(HTTPTransport.failure(error)); completionHandler(nil)
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust { completionHandler(.performDefaultHandling, nil); return }
        let methods = [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest]
        let url = task.currentRequest?.url
        guard methods.contains(space.authenticationMethod), challenge.previousFailureCount == 0,
              let url = url, NetworkPolicy.authenticationScope(url, base: base),
              space.host.lowercased() == base.host?.lowercased(), space.port == (base.port ?? (base.scheme?.lowercased() == "https" ? 443 : 80)),
              (!credentials.username.isEmpty || !credentials.password.isEmpty) else {
            RuntimeDiagnostics.shared.record(subsystem: .network, protocolKind: protocolKind, action: .auth, phase: .auth,
                                             outcome: .fail, failureCode: .authentication, endpoint: .classify(base))
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        RuntimeDiagnostics.shared.record(subsystem: .network, protocolKind: protocolKind, action: .auth, phase: .auth, outcome: .ok,
                                         endpoint: .classify(base), detailCode: space.authenticationMethod == NSURLAuthenticationMethodHTTPDigest ? .digestChallenge : .basicChallenge)
        completionHandler(.useCredential, URLCredential(user: credentials.username, password: credentials.password, persistence: .none))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        progress?(totalBytesSent, totalBytesExpectedToSend)
    }
}

struct HTTPResponse {
    let data: Data
    let response: HTTPURLResponse
    var validator: String? { response.value(forHTTPHeaderField: "ETag") ?? response.value(forHTTPHeaderField: "Last-Modified") }
}
struct HTTPTransport {
    let source: NetworkSource
    let credentials: SourceCredentials
    private func session(progress: (@Sendable (Int64, Int64) -> Void)? = nil) throws -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        config.httpShouldSetCookies = false; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 45; config.timeoutIntervalForResource = 3600
        config.httpMaximumConnectionsPerHost = source.concurrency
        return try URLSession(configuration: config, delegate: HTTPRequestDelegate(base: source.baseURL, protocolKind: DiagnosticProtocol(source.kind), credentials: credentials, allowHTTP: source.allowHTTP, progress: progress), delegateQueue: nil)
    }
    func request(_ url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil) throws -> URLRequest {
        do { try NetworkPolicy.validate(url, allowHTTP: source.allowHTTP) }
        catch { source.recordDiagnostic(.open, failure: DiagnosticError.classify(error), phase: .validate); throw error }
        var request = URLRequest(url: url); request.httpMethod = method; request.httpBody = body
        request.allHTTPHeaderFields = headers; request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let base = try source.baseURL
        if NetworkPolicy.authenticationScope(url, base: base) {
            if !credentials.token.isEmpty {
                switch source.kind {
                case .plex: request.setValue(credentials.token, forHTTPHeaderField: "X-Plex-Token")
                case .emby, .jellyfin: request.setValue(credentials.token, forHTTPHeaderField: "X-Emby-Token")
                default: break
                }
            }
            if [.webDAV, .opds].contains(source.kind),
               request.value(forHTTPHeaderField: "Authorization") == nil,
               (!credentials.username.isEmpty || !credentials.password.isEmpty) {
                let raw = "\(credentials.username):\(credentials.password)"
                request.setValue("Basic " + Data(raw.utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
                source.recordDiagnostic(.auth, phase: .auth, outcome: .ok, detailCode: .preemptiveBasic)
            }
        }
        return request
    }
    func send(_ request: URLRequest, limit: Int = SafeXML.maxBytes, preserveHTTPStatus: Bool = false) async throws -> HTTPResponse {
        let session = try session(); defer { session.invalidateAndCancel() }
        do {
            let (bytes, raw) = try await session.bytes(for: request)
            if let failure = (session.delegate as? HTTPRequestDelegate)?.redirectFailure { throw failure }
            guard let response = raw as? HTTPURLResponse else { throw NetworkFailure.malformed }
            record(request, phase: .response, outcome: (200..<300).contains(response.statusCode) ? .ok : .fail, status: response.statusCode)
            guard (200..<300).contains(response.statusCode) else {
                if preserveHTTPStatus { throw MediaServerHttpError(status: response.statusCode) }
                throw NetworkFailure.http(response.statusCode)
            }
            guard request.httpMethod == "HEAD" || response.expectedContentLength < 0 || response.expectedContentLength <= limit else { throw NetworkFailure.tooLarge }
            var data = Data(); data.reserveCapacity(min(limit, 65_536))
            for try await byte in bytes {
                if data.count & 0xffff == 0 { try Task.checkCancellation() }
                guard data.count < limit else { throw NetworkFailure.tooLarge }; data.append(byte)
            }
            return HTTPResponse(data: data, response: response)
        } catch {
            record(request, phase: .complete, outcome: .fail, failure: DiagnosticError.classify(error))
            if preserveHTTPStatus, error is MediaServerHttpError { throw error }; throw Self.failure(error)
        }
    }
    func inspect(_ request: URLRequest, preserveHTTPStatus: Bool = false) async throws -> HTTPURLResponse {
        let session = try session(); defer { session.invalidateAndCancel() }
        do {
            let (_, raw) = try await session.bytes(for: request)
            if let failure = (session.delegate as? HTTPRequestDelegate)?.redirectFailure { throw failure }
            guard let response = raw as? HTTPURLResponse else { throw NetworkFailure.malformed }
            record(request, phase: .response, outcome: (200..<300).contains(response.statusCode) ? .ok : .fail, status: response.statusCode)
            guard (200..<300).contains(response.statusCode) else {
                if preserveHTTPStatus { throw MediaServerHttpError(status: response.statusCode) }
                throw NetworkFailure.http(response.statusCode)
            }
            return response
        } catch {
            record(request, phase: .complete, outcome: .fail, failure: DiagnosticError.classify(error))
            if preserveHTTPStatus, error is MediaServerHttpError { throw error }; throw Self.failure(error)
        }
    }
    func pipe(_ request: URLRequest, response accept: (HTTPURLResponse) async throws -> Void, bytes consume: (Data) async throws -> Void) async throws {
        let session = try session(); defer { session.invalidateAndCancel() }
        do {
            let (bytes, raw) = try await session.bytes(for: request)
            if let failure = (session.delegate as? HTTPRequestDelegate)?.redirectFailure { throw failure }
            guard let response = raw as? HTTPURLResponse else { throw NetworkFailure.malformed }
            record(request, phase: .response, outcome: (200..<300).contains(response.statusCode) ? .ok : .fail, status: response.statusCode)
            guard (200..<300).contains(response.statusCode) else { throw MediaServerHttpError(status: response.statusCode) }
            try await accept(response)
            var block = Data()
            for try await byte in bytes {
                block.append(byte)
                if block.count >= 512 * 1024 { try Task.checkCancellation(); try await consume(block); block.removeAll(keepingCapacity: true) }
            }
            if !block.isEmpty { try Task.checkCancellation(); try await consume(block) }
        } catch {
            record(request, phase: .complete, outcome: .fail, failure: DiagnosticError.classify(error))
            if error is MediaServerHttpError { throw error }; throw Self.failure(error)
        }
    }
    func download(_ request: URLRequest, to destination: URL, limit: Int64, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let session = try session(); defer { session.invalidateAndCancel() }
        do {
            let (bytes, raw) = try await session.bytes(for: request)
            if let failure = (session.delegate as? HTTPRequestDelegate)?.redirectFailure { throw failure }
            guard let response = raw as? HTTPURLResponse else { throw NetworkFailure.malformed }
            record(request, phase: .response, outcome: response.statusCode == 200 ? .ok : .fail, status: response.statusCode)
            guard response.statusCode == 200 else { throw NetworkFailure.server }
            guard response.expectedContentLength <= limit else { throw NetworkFailure.tooLarge }
            let handle = try FileHandle(forWritingTo: destination); defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            var block = Data(); var count: Int64 = 0
            for try await byte in bytes {
                block.append(byte)
                if block.count >= 65_536 {
                    try Task.checkCancellation(); count += Int64(block.count)
                    guard count <= limit else { throw NetworkFailure.tooLarge }
                    try handle.write(contentsOf: block); block.removeAll(keepingCapacity: true); progress(count, response.expectedContentLength)
                }
            }
            count += Int64(block.count); guard count <= limit else { throw NetworkFailure.tooLarge }
            try handle.write(contentsOf: block)
            guard response.expectedContentLength < 0 || count == response.expectedContentLength else { throw NetworkFailure.changed }
            progress(count, count)
        } catch {
            record(request, phase: .complete, outcome: .fail, failure: DiagnosticError.classify(error))
            throw Self.failure(error)
        }
    }
    func upload(_ request: URLRequest, file: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let session = try session(progress: progress); defer { session.invalidateAndCancel() }
        do {
            let (_, raw) = try await session.upload(for: request, fromFile: file)
            if let failure = (session.delegate as? HTTPRequestDelegate)?.redirectFailure { throw failure }
            guard let response = raw as? HTTPURLResponse else { throw NetworkFailure.malformed }
            record(request, phase: .response, outcome: (200..<300).contains(response.statusCode) ? .ok : .fail, status: response.statusCode)
            guard (200..<300).contains(response.statusCode) else { throw NetworkFailure.http(response.statusCode) }
        } catch {
            record(request, phase: .complete, outcome: .fail, failure: DiagnosticError.classify(error))
            throw Self.failure(error)
        }
    }
    private func record(_ request: URLRequest, phase: DiagnosticPhase, outcome: DiagnosticOutcome, status: Int? = nil, failure: DiagnosticError? = nil) {
        let action: DiagnosticAction
        switch request.httpMethod {
        case "OPTIONS": action = .options
        case "PROPFIND": action = .propfind
        case "HEAD": action = .stat
        case "PUT", "POST", "MKCOL", "MOVE", "DELETE": action = .upload
        default: action = .read
        }
        RuntimeDiagnostics.shared.record(subsystem: .network, protocolKind: DiagnosticProtocol(source.kind), action: action,
                                         phase: failure?.phase ?? phase, outcome: failure?.outcome ?? outcome,
                                         failureCode: failure?.failureCode ?? (outcome == .fail ? status.map { DiagnosticFailureCode(NetworkFailure.http($0)) } ?? .unknown : .none), httpStatus: status ?? failure?.httpStatus,
                                         osErrorCode: failure?.osErrorCode, endpoint: .classify(request.url),
                                         detailCode: failure?.detailCode ?? (action == .propfind ? .propfindDepth1 : .none))
    }
    static func failure(_ error: Error) -> NetworkFailure {
        if let error = error as? MediaServerHttpError { return .http(error.status) }
        if let error = error as? NetworkFailure { return error }
        if error is CancellationError { return .cancelled }
        if let error = error as? URLError {
            switch error.code {
            case .cancelled: return .cancelled
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid: return .tls
            case .userAuthenticationRequired, .userCancelledAuthentication: return .authentication
            default: return .offline
            }
        }
        return .server
    }
}
