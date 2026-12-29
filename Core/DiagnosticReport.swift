import Foundation

enum Probe: String, Codable, CaseIterable, Hashable {
    case appStart = "app_start", sandbox, preferences, libraryIndex = "library_index"
    case imageDecode = "image_decode", zipStored = "zip_stored", zipDeflate = "zip_deflate"
    case pdfRender = "pdf_render", txtEncoding = "txt_encoding", chapterParser = "chapter_parser"
    case turnRules = "turn_rules", privacyFilter = "privacy_filter", realDeviceGestures = "real_device_gestures"
    case networkPolicy = "network_policy", networkParsers = "network_parsers", transferRules = "transfer_rules", smbRuntime = "smb_runtime"
    case playbackRules = "playback_rules", playbackRuntime = "playback_runtime"
}
enum ProbeStatus: String, Codable { case pass, fail, timeout, unknown, untested }
enum BuildChannel: String, Codable { case github, codemagic, local }
enum DeviceClass: String, Codable { case iphone, ipad, other }
struct DiagnosticReport: Encodable {
    let schemaVersion = 1
    let appVersion = "1.1.0"
    let build = 4
    let rulesVersion = "1.14.28.1"
    let buildChannel: BuildChannel
    let deviceClass: DeviceClass
    private let systemVersion: String
    let isPhysicalDevice: Bool
    private(set) var probes: [String: ProbeStatus]
    enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion = "schema_version", appVersion = "app_version", build
        case rulesVersion = "rules_version", buildChannel = "build_channel", deviceClass = "device_class"
        case systemVersion = "system_version", isPhysicalDevice = "is_physical_device", probes
    }
    init(channel: BuildChannel, device: DeviceClass, systemMajor: Int, systemMinor: Int, physical: Bool, statuses: [Probe: ProbeStatus]) {
        buildChannel = channel; deviceClass = device; isPhysicalDevice = physical
        systemVersion = "\(min(99, max(0, systemMajor))).\(min(99, max(0, systemMinor)))"
        probes = Dictionary(uniqueKeysWithValues: Probe.allCases.map { ($0.rawValue, statuses[$0] ?? .untested) })
    }
    func json() throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
    func markdown() throws -> String {
        "# LocalViewer Reader\n\n```json\n" + (try json()) + "\n```\n"
    }
}
