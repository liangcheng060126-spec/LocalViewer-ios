import AVFoundation
import UniformTypeIdentifiers

@MainActor final class PlaybackResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    let provider: any RemoteProvider
    let entry: RemoteEntry
    let stat: ResourceStat
    var failure: ((Error) -> Void)?
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    init(provider: any RemoteProvider, entry: RemoteEntry, stat: ResourceStat) { self.provider = provider; self.entry = entry; self.stat = stat }
    func asset() -> AVURLAsset {
        let url = URL(string: "localviewer-media://resource/" + UUID().uuidString + "." + (entry.suggestedFilename as NSString).pathExtension)!
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: .main)
        return asset
    }
    nonisolated func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        Task { @MainActor [weak self] in self?.start(request) }; return true
    }
    nonisolated func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        Task { @MainActor [weak self] in self?.tasks.removeValue(forKey: ObjectIdentifier(request))?.cancel() }
    }
    private func start(_ request: AVAssetResourceLoadingRequest) {
        guard !request.isCancelled else { return }
        let id = ObjectIdentifier(request)
        guard tasks.count < 16 else { request.finishLoading(with: URLError(.resourceUnavailable)); return }
        tasks[id] = Task { [weak self] in
            guard let self = self else { return }
            defer { self.tasks[id] = nil }
            do {
                if let info = request.contentInformationRequest {
                    info.contentType = UTType(filenameExtension: (self.entry.suggestedFilename as NSString).pathExtension)?.identifier ?? UTType.data.identifier
                    info.contentLength = self.stat.size; info.isByteRangeAccessSupported = true
                }
                if let dataRequest = request.dataRequest {
                    var offset = max(dataRequest.currentOffset, dataRequest.requestedOffset)
                    let amount = Int64(dataRequest.requestedLength)
                    guard offset >= 0, dataRequest.requestedOffset >= 0, amount >= 0, dataRequest.requestedOffset <= Int64.max - amount else { throw NetworkFailure.rangeUnsupported }
                    let end = dataRequest.requestsAllDataToEndOfResource ? self.stat.size : min(self.stat.size, dataRequest.requestedOffset + amount)
                    while offset < end {
                        try Task.checkCancellation()
                        guard !request.isCancelled else { return }
                        let next = min(offset + 512 * 1024, end)
                        let bytes = try await self.provider.read(self.entry, range: offset..<next, validator: self.stat.validator)
                        try Task.checkCancellation()
                        guard !request.isCancelled, bytes.count == next - offset else { throw NetworkFailure.changed }
                        dataRequest.respond(with: bytes); offset = next
                    }
                }
                if !request.isCancelled { request.finishLoading() }
            } catch {
                if !Task.isCancelled, !request.isCancelled { self.failure?(error); request.finishLoading(with: error) }
            }
        }
    }
    func cancel() { tasks.values.forEach { $0.cancel() }; tasks = [:] }
}
