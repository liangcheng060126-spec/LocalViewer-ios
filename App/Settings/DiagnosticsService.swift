import Foundation
import UIKit
import PDFKit
import Combine
import AMSMB2
import MobileVLCKit

// ProbeLatch lives in Core so the exact timeout/completion race is unit tested.

@MainActor final class DiagnosticsService: ObservableObject {
    @Published private(set) var report: DiagnosticReport?
    @Published private(set) var running = false
    private var current: Task<DiagnosticReport?, Never>?
    private var generation = 0
    private var automaticTask: Task<Void, Never>?
    private var automaticCompleted = false
    func scheduleAutomatic(store: LibraryStore) {
        guard !automaticCompleted else { return }
        automaticTask?.cancel()
        automaticTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
            guard let self = self, UIApplication.shared.applicationState == .active else { return }
            if await self.run(store: store) != nil { self.automaticCompleted = true }
        }
    }
    func run(store: LibraryStore) async -> DiagnosticReport? {
        if let current = current {
            let token = generation
            let result = await current.value
            return token == generation ? result : nil
        }
        running = true; generation += 1
        let token = generation
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let device: DeviceClass = UIDevice.current.userInterfaceIdiom == .pad ? .ipad : .iphone
        #if targetEnvironment(simulator)
        let physical = false
        #else
        let physical = true
        #endif
        let channel = BuildChannel(rawValue: Bundle.main.object(forInfoDictionaryKey: "LVBuildChannel") as? String ?? "local") ?? .local
        let task = Task.detached(priority: .utility) { () -> DiagnosticReport? in
            let start = Date()
            var statuses: [Probe: ProbeStatus] = [:]
            for probe in Probe.allCases {
                if Task.isCancelled { return nil }
                if MilestoneProbes.deviceOnly.contains(probe) { statuses[probe] = .untested; continue }
                if Date().timeIntervalSince(start) > 5 { statuses[probe] = .timeout; continue }
                let budget = min(1.2, max(0, 5 - Date().timeIntervalSince(start)))
                statuses[probe] = await Self.timed(probe, store: store, budget: budget)
            }
            if Task.isCancelled { return nil }
            return DiagnosticReport(channel: channel, device: device, systemMajor: os.majorVersion, systemMinor: os.minorVersion, physical: physical, statuses: statuses)
        }
        current = task
        let result = await task.value
        guard token == generation else { return nil }
        report = result; current = nil; running = false
        return result
    }
    func cancel() { generation += 1; automaticTask?.cancel(); automaticTask = nil; current?.cancel(); current = nil; running = false }
    nonisolated private static func timed(_ probe: Probe, store: LibraryStore, budget: Double) async -> ProbeStatus {
        guard budget > 0 else { return .timeout }
        return await withCheckedContinuation { continuation in
            let latch = ProbeLatch(continuation)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + budget) { latch.finish(.timeout) }
            if probe == .libraryIndex {
                Task { let valid = await store.validateIndex(); latch.finish(valid ? .pass : .fail) }
            } else {
                DispatchQueue.global(qos: .utility).async { latch.finish(Self.check(probe) ? .pass : .fail) }
            }
        }
    }
    nonisolated private static func check(_ probe: Probe) -> Bool {
        do {
            switch probe {
            case .epubParser, .comicInfo, .themeFolders, .webDAVParser, .mediaCatalog, .rangeRules, .cueParser, .subtitleParser, .backupCrypto, .migration:
                return try MilestoneProbes.check(probe)
            case .smbFramework: return Bundle(for: SMB2Manager.self).isLoaded
            case .vlcFramework: return Bundle(for: VLCMediaPlayer.self).isLoaded
            case .devicePiP, .deviceLockScreen, .deviceHDR, .deviceHeadphones: return false
            case .appStart: return true
            case .playbackRules:
                var retry = NetworkPlaybackRetry()
                _ = retry.update(failure: .network, now: 0, active: true, playIntent: true)
                return retry.deadline == 180 && PlaybackRouter.engine(filename: "probe.mkv") == .software
            case .playbackRuntime: return false
            case .sandbox:
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: file) }
                try Data([1, 2, 3]).write(to: file, options: .atomic)
                return try Data(contentsOf: file) == Data([1, 2, 3])
            case .preferences:
                let name = "LocalViewer.Probe." + UUID().uuidString
                guard let defaults = UserDefaults(suiteName: name) else { return false }
                defer { defaults.removePersistentDomain(forName: name) }
                defaults.set(17, forKey: "value"); return defaults.integer(forKey: "value") == 17
            case .imageDecode:
                guard let image = UIImage(data: ProbeFixtures.image) else { return false }; return image.cgImage != nil
            case .zipStored, .zipDeflate:
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: url) }
                try (probe == .zipStored ? ProbeFixtures.stored : ProbeFixtures.deflate).write(to: url)
                let zip = try ZIPReader(url: url)
                guard let first = zip.entries.first else { return false }
                return try zip.data(for: first) == Data("hello".utf8)
            case .pdfRender:
                let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 40, height: 60))
                let data = renderer.pdfData { context in context.beginPage(); UIColor.black.setFill(); context.cgContext.fill(CGRect(x: 5, y: 5, width: 20, height: 20)) }
                guard let page = PDFDocument(data: data)?.page(at: 0) else { return false }
                return page.thumbnail(of: CGSize(width: 40, height: 60), for: .cropBox).cgImage != nil
            case .txtEncoding:
                let source = "第一章 中文。"
                for charset in [TextCharset.utf8, .utf16LE, .utf16BE, .gb18030, .gbk, .big5] {
                    guard let encoding = charset.encoding, let data = source.data(using: encoding), try TextDecoder.decode(data, preferred: charset).text == source else { return false }
                }
                return true
            case .chapterParser:
                return try ChapterParser.parse("第一章 标题\n" + String(repeating: "正文", count: 50)).chapters.count == 1
            case .turnRules:
                return ReaderRules.turnsPerSecond(-1) == 12 && ReaderRules.turnsPerSecond(0) == 2 && HoldGesture.pending.updated(dx: 120, dy: 0) == .page && ReaderRules.mode(saved: 0, layout: .webtoon) == .scroll
            case .privacyFilter:
                let report = DiagnosticReport(channel: .local, device: .other, systemMajor: 0, systemMinor: 0, physical: false, statuses: [:])
                let json = try report.json()
                guard let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return false }
                return Set(object.keys) == Set(DiagnosticReport.CodingKeys.allCases.map(\.rawValue)) && !["secret.pdf", "https://", "192.168.1.1", "token", "password", "UDID", "stack"].contains(where: { json.contains($0) })
            case .networkPolicy:
                let a = URL(string: "https://primary.invalid/")!, b = URL(string: "https://alternate.invalid/")!
                let redirected = try NetworkPolicy.redirect(from: a, to: b, headers: ["Authorization": "probe"], allowHTTP: false, hops: 0)
                return redirected.1.isEmpty && !NetworkPolicy.sameOrigin(a, b)
            case .networkParsers:
                let data = Data("<feed xmlns=\"http://www.w3.org/2005/Atom\"><entry><id>probe</id><title>probe</title><link type=\"application/epub+zip\" rel=\"http://opds-spec.org/acquisition\" href=\"book.epub\"/></entry></feed>".utf8)
                return try OPDSParser.parse(data, base: URL(string: "https://probe.invalid/")!).entries.first?.kind == .epub
            case .transferRules: return try TransferRules.applying(.pause, to: .running) == .paused && TransferRules.applying(.resume, to: .paused) == .queued
            case .libraryIndex, .realDeviceGestures, .smbRuntime: return false
            }
        } catch { return false }
    }
}
