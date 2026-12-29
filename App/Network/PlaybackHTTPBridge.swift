import Foundation
import Network
import UniformTypeIdentifiers
private struct BridgeClientDisconnected: Error {}

// Only a loopback listener with an unguessable, session-only route. No credentials
// are given to libvlc or AVPlayer; all origin reads keep HTTPTransport's policy.
@MainActor final class PlaybackHTTPBridge {
    private let provider: any RemoteProvider
    private let entry: RemoteEntry
    private let stat: ResourceStat
    private let source: NetworkSource
    private let transport: HTTPTransport
    private let token = UUID().uuidString
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var jobs: [UUID: Task<Void, Never>] = [:]
    private var routes: [String: URL] = [:]
    private var hls = false
    private var readiness: CheckedContinuation<NWEndpoint.Port, Error>?
    private var readinessTimeout: Task<Void, Never>?
    var failure: ((Error) -> Void)?
    init(provider: any RemoteProvider, entry: RemoteEntry, stat: ResourceStat, source: NetworkSource, credentials: SourceCredentials) {
        self.provider = provider; self.entry = entry; self.stat = stat; self.source = source
        transport = HTTPTransport(source: source, credentials: credentials)
    }
    func start() async throws -> URL {
        hls = (entry.path as NSString).pathExtension.lowercased() == "m3u8"
        if hls { routes["/" + token + "/index.m3u8"] = try await provider.stream(entry).playback.url }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in Task { @MainActor in self?.accept(connection) } }
        let port: NWEndpoint.Port = try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                readiness = continuation
                listener.stateUpdateHandler = { [weak self] state in Task { @MainActor in self?.listenerState(state) } }
                listener.start(queue: .main)
                readinessTimeout = Task { [weak self] in
                    do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                    self?.finishReady(.failure(PlaybackFailure.timeout)); self?.listener?.cancel()
                }
            }
        }, onCancel: { [weak self] in Task { @MainActor in self?.stop() } })
        let suffix = hls ? "index.m3u8" : "media." + (entry.suggestedFilename as NSString).pathExtension
        return URL(string: "http://127.0.0.1:\(port.rawValue)/\(token)/\(suffix)")!
    }
    private func listenerState(_ state: NWListener.State) {
        switch state {
        case .ready: if let port = listener?.port { finishReady(.success(port)) } else { finishReady(.failure(NetworkFailure.offline)) }
        case .failed(let error): finishReady(.failure(error))
        case .cancelled: finishReady(.failure(CancellationError()))
        default: break
        }
    }
    private func finishReady(_ result: Result<NWEndpoint.Port, Error>) {
        let continuation = readiness; readiness = nil; readinessTimeout?.cancel(); readinessTimeout = nil
        continuation?.resume(with: result)
    }
    private func accept(_ connection: NWConnection) {
        guard connections.count < 12 else { connection.cancel(); return }
        let id = UUID(); connections[id] = connection; connection.start(queue: .main)
        receive(connection, id: id, accumulated: Data())
    }
    private func receive(_ connection: NWConnection, id: UUID, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self = self, self.connections[id] != nil else { return }
                var bytes = accumulated; bytes.append(data ?? Data())
                guard bytes.count <= 16 * 1024, error == nil else { self.close(id); return }
                if let end = bytes.range(of: Data("\r\n\r\n".utf8)), let header = String(data: bytes[..<end.lowerBound], encoding: .utf8) {
                    self.jobs[id] = Task { [weak self] in await self?.respond(header, connection: connection, id: id) }
                } else if !complete { self.receive(connection, id: id, accumulated: bytes) }
                else { self.close(id) }
            }
        }
    }
    private func send(_ bytes: Data, on connection: NWConnection) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: bytes, completion: .contentProcessed { error in
                if error != nil { continuation.resume(throwing: BridgeClientDisconnected()) } else { continuation.resume() }
            })
        }
    }
    private func respond(_ header: String, connection: NWConnection, id: UUID) async {
        defer { close(id) }
        do {
            let lines = header.components(separatedBy: "\r\n"), request = (header.components(separatedBy: "\r\n").first ?? "").split(separator: " ")
            guard request.count == 3, ["GET", "HEAD"].contains(request[0]), request[1].hasPrefix("/" + token + "/"), !request[1].contains("..") else { throw NetworkFailure.permission }
            if hls {
                guard let target = routes[String(request[1])] else { throw NetworkFailure.notFound }
                if target.pathExtension.lowercased() == "m3u8" {
                    let response = try await transport.send(transport.request(target), limit: PlaylistParser.maxBytes, preserveHTTPStatus: true)
                    let bytes = try rewriteHLS(response.data, base: response.response.url ?? target)
                    try await send(Data("HTTP/1.1 200 OK\r\nContent-Length: \(bytes.count)\r\nContent-Type: application/vnd.apple.mpegurl\r\nConnection: close\r\n\r\n".utf8), on: connection)
                    if request[0] == "GET" { try await send(bytes, on: connection) }
                } else {
                    var headers: [String: String] = [:]
                    if let line = lines.first(where: { $0.lowercased().hasPrefix("range:") }) {
                        let value = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                        guard PlaybackHTTPRules.validForwardRange(value) else { throw NetworkFailure.rangeUnsupported }; headers["Range"] = value
                    }
                    try await transport.pipe(transport.request(target, method: String(request[0]), headers: headers), response: { [weak self] response in
                        guard let self = self else { throw CancellationError() }
                        var head = "HTTP/1.1 \(response.statusCode) OK\r\nConnection: close\r\nContent-Type: \(response.mimeType ?? "application/octet-stream")\r\n"
                        if response.expectedContentLength >= 0 { head += "Content-Length: \(response.expectedContentLength)\r\n" }
                        if let range = response.value(forHTTPHeaderField: "Content-Range") { head += "Content-Range: \(range)\r\n" }
                        try await self.send(Data((head + "\r\n").utf8), on: connection)
                    }, bytes: { [weak self] bytes in guard let self = self else { throw CancellationError() }; try await self.send(bytes, on: connection) })
                }
                return
            }
            guard String(request[1]) == "/" + token + "/media." + (entry.suggestedFilename as NSString).pathExtension else { throw NetworkFailure.notFound }
            let rangeHeader = lines.first(where: { $0.lowercased().hasPrefix("range:") }).map { $0.dropFirst(6).trimmingCharacters(in: .whitespaces) }
            let requested = try PlaybackHTTPRules.range(rangeHeader, size: stat.size)
            let range = requested ?? (Int64(0)..<stat.size), partial = requested != nil
            let contentType = UTType(filenameExtension: (entry.suggestedFilename as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            var response = "HTTP/1.1 \(partial ? "206 Partial Content" : "200 OK")\r\nAccept-Ranges: bytes\r\nContent-Length: \(range.count)\r\nContent-Type: \(contentType)\r\nConnection: close\r\n"
            if partial { response += "Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(stat.size)\r\n" }
            try await send(Data((response + "\r\n").utf8), on: connection)
            if request[0] == "GET" {
                var offset = range.lowerBound
                while offset < range.upperBound {
                    try Task.checkCancellation()
                    let end = min(offset + 512 * 1024, range.upperBound)
                    let bytes = try await provider.read(entry, range: offset..<end, validator: stat.validator)
                    guard bytes.count == end - offset else { throw NetworkFailure.changed }
                    try await send(bytes, on: connection); offset = end
                }
            }
        } catch {
            if !Task.isCancelled, !(error is BridgeClientDisconnected) { failure?(error) }
            try? await send(Data("HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), on: connection)
        }
    }
    private func rewriteHLS(_ data: Data, base: URL) throws -> Data {
        guard data.count <= PlaylistParser.maxBytes, let text = String(data: data, encoding: .utf8) else { throw NetworkFailure.malformed }
        func route(_ reference: String) throws -> String {
            guard let target = URL(string: reference, relativeTo: base)?.absoluteURL,
                  NetworkPolicy.sameOrigin(target, try source.baseURL) else { throw NetworkFailure.permission }
            try NetworkPolicy.validate(target, allowHTTP: source.allowHTTP)
            if let existing = routes.first(where: { $0.value == target })?.key { return existing }
            guard routes.count < 20_000 else { throw NetworkFailure.tooLarge }
            let key = "/" + token + "/" + UUID().uuidString + "." + target.pathExtension
            routes[key] = target; return key
        }
        let regex = try NSRegularExpression(pattern: "URI=\"([^\"]+)\"")
        let lines = try text.components(separatedBy: .newlines).map { raw -> String in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return line }
            if !line.hasPrefix("#") { return try route(line) }
            var result = line
            for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)).reversed() {
                guard let range = Range(match.range(at: 1), in: result) else { throw NetworkFailure.malformed }
                result.replaceSubrange(range, with: try route(String(result[range])))
            }
            return result
        }
        return Data(lines.joined(separator: "\n").utf8)
    }
    private func close(_ id: UUID) { connections.removeValue(forKey: id)?.cancel(); jobs[id] = nil }
    func stop() {
        finishReady(.failure(CancellationError()))
        listener?.cancel(); listener = nil
        jobs.values.forEach { $0.cancel() }; jobs = [:]
        connections.values.forEach { $0.cancel() }; connections = [:]; routes = [:]
    }
}
