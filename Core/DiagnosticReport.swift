import Foundation

enum Probe: String, Codable, CaseIterable, Hashable {
    case appStart = "app_start", sandbox, preferences, libraryIndex = "library_index"
    case imageDecode = "image_decode", zipStored = "zip_stored", zipDeflate = "zip_deflate"
    case pdfRender = "pdf_render", txtEncoding = "txt_encoding", chapterParser = "chapter_parser"
    case turnRules = "turn_rules", privacyFilter = "privacy_filter", realDeviceGestures = "real_device_gestures"
    case networkPolicy = "network_policy", networkParsers = "network_parsers", transferRules = "transfer_rules", smbRuntime = "smb_runtime"
    case playbackRules = "playback_rules", playbackRuntime = "playback_runtime"
    case epubParser = "epub_parser", comicInfo = "comic_info", themeFolders = "theme_folders"
    case webDAVParser = "webdav_parser", mediaCatalog = "media_catalog", rangeRules = "range_rules"
    case cueParser = "cue_parser", subtitleParser = "subtitle_parser", backupCrypto = "backup_crypto", migration = "migration"
    case smbFramework = "smb_framework", vlcFramework = "vlc_framework"
    case devicePiP = "device_pip", deviceLockScreen = "device_lock_screen", deviceHDR = "device_hdr", deviceHeadphones = "device_headphones"
}
enum ProbeStatus: String, Codable { case pass, fail, timeout, unknown, untested }
enum BuildChannel: String, Codable { case github, codemagic, local }
enum DeviceClass: String, Codable { case iphone, ipad, other }
struct DiagnosticReport: Encodable {
    let schemaVersion = 1
    let appVersion = "1.1.3"
    let build = 10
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
