import AVFoundation
import UIKit

@MainActor final class PlaybackResource {
    let url: URL
    let lease: FilesLease?
    let loader: PlaybackResourceLoader?
    let bridge: PlaybackHTTPBridge?
    let valid: () -> Bool
    var failure: ((Error) -> Void)? {
        didSet { loader?.failure = failure; bridge?.failure = failure }
    }
    init(url: URL, lease: FilesLease? = nil, loader: PlaybackResourceLoader? = nil, bridge: PlaybackHTTPBridge? = nil, valid: @escaping () -> Bool = { true }) {
        self.url = url; self.lease = lease; self.loader = loader; self.bridge = bridge; self.valid = valid
    }
    func asset() -> AVURLAsset { loader?.asset() ?? AVURLAsset(url: url) }
    func close() { loader?.cancel(); bridge?.stop() }
}
@MainActor protocol VideoEngineProtocol: AnyObject {
    var kind: PlaybackEngineKind { get }
    var phase: PlaybackPhase { get }
    var position: Int64 { get }
    var duration: Int64 { get }
    var surface: UIView { get }
    var playerLayer: AVPlayerLayer? { get }
    var audioTracks: [MediaTrack] { get }
    var subtitleTracks: [MediaTrack] { get }
    var chapters: [MediaChapter] { get }
    var changed: (() -> Void)? { get set }
    func open(_ resource: PlaybackResource, start: Int64, rate: Float) async throws
    func play()
    func pause()
    func seek(_ milliseconds: Int64)
    func setRate(_ rate: Float)
    func setVolume(_ volume: Float)
    func setScale(_ scale: VideoScale)
    func selectAudio(_ id: Int)
    func selectSubtitle(_ id: Int)
    func stop()
}
enum PlaybackErrors {
    static func failure(_ error: Error, httpStatus: Int? = nil) -> PlaybackFailure {
        if let error = error as? MediaServerHttpError {
            switch error.status { case 401: return .authentication; case 403: return .permission; case 404: return .missing; default: return .http }
        }
        if let httpStatus = httpStatus, (400...599).contains(httpStatus) { return .http }
        if let failure = error as? PlaybackFailure { return failure }
        if let failure = error as? NetworkFailure {
            switch failure {
            case .offline: return .network
            case .server: return .http
            case .authentication: return .authentication
            case .permission, .tls, .insecureTransport, .approvalRequired, .identityMismatch: return .permission
            case .notFound: return .missing
            case .rangeUnsupported, .changed: return .range
            case .cancelled: return .cancelled
            default: return .codec
            }
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch URLError.Code(rawValue: ns.code) {
            case .timedOut: return .timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed: return .network
            case .userAuthenticationRequired, .userCancelledAuthentication: return .authentication
            case .noPermissionsToReadFile, .serverCertificateUntrusted, .secureConnectionFailed: return .permission
            case .fileDoesNotExist: return .missing
            case .cancelled: return .cancelled
            default: return .codec
            }
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error { return failure(underlying) }
        return .codec
    }
}
