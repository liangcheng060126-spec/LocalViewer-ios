import Foundation
import Network
import Combine

@MainActor final class LocalServerDiscovery: ObservableObject {
    @Published private(set) var endpoints: [NWEndpoint] = []
    @Published private(set) var denied = false
    private var browser: NWBrowser?
    func start() {
        stop(); denied = false
        let browser = NWBrowser(for: .bonjour(type: "_smb._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] values, _ in
            let endpoints = values.map(\.endpoint).sorted { String(describing: $0) < String(describing: $1) }
            Task { @MainActor [weak self] in self?.endpoints = endpoints }
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .waiting = state { Task { @MainActor [weak self] in self?.denied = true } }
            if case .failed = state { Task { @MainActor [weak self] in self?.denied = true } }
        }
        self.browser = browser; browser.start(queue: .main)
    }
    func resolve(_ endpoint: NWEndpoint) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let connection = NWConnection(to: endpoint, using: .tcp)
            let latch = DiscoveryResolution(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let remote = connection.currentPath?.remoteEndpoint, case .hostPort(let host, let port) = remote {
                        var parts = URLComponents(); parts.scheme = "smb"; parts.host = String(describing: host); parts.port = Int(port.rawValue)
                        if let url = parts.url { latch.finish(.success(url.absoluteString)) } else { latch.finish(.failure(NetworkFailure.invalidAddress)) }
                    } else { latch.finish(.failure(NetworkFailure.offline)) }; connection.cancel()
                case .failed, .cancelled: latch.finish(.failure(NetworkFailure.offline))
                default: break
                }
            }
            connection.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { latch.finish(.failure(NetworkFailure.offline)); connection.cancel() }
        }
    }
    func stop() { browser?.cancel(); browser = nil; endpoints = [] }
}
private final class DiscoveryResolution: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    init(_ continuation: CheckedContinuation<String, Error>) { self.continuation = continuation }
    func finish(_ result: Result<String, Error>) {
        lock.lock(); let pending = continuation; continuation = nil; lock.unlock(); pending?.resume(with: result)
    }
}
