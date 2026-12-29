import Foundation

enum MilestoneProbes {
    static let deviceOnly: Set<Probe> = [.realDeviceGestures, .smbRuntime, .playbackRuntime, .devicePiP, .deviceLockScreen, .deviceHDR, .deviceHeadphones]
    static func check(_ probe: Probe) throws -> Bool {
        switch probe {
        case .epubParser:
            let files = ["META-INF/container.xml": "<container><rootfile full-path=\"book.opf\"/></container>",
                "book.opf": "<package><manifest><item id=\"one\" href=\"one.xhtml\" media-type=\"application/xhtml+xml\"/></manifest><spine><itemref idref=\"one\"/></spine></package>",
                "one.xhtml": "<html><body><h1>Probe</h1><p>Offline</p></body></html>"]
            let document = try EPUBParser.parse(names: Set(files.keys)) { name in guard let text = files[name] else { throw DocumentError.corrupt }; return Data(text.utf8) }
            return document.hasBodyText && document.chapters.count == 1
        case .comicInfo: return ComicInfoParser.parse(Data("<ComicInfo><Series>Probe</Series><Number>1</Number></ComicInfo>".utf8))?.number == "1"
        case .themeFolders:
            let theme = ThemeConfiguration()
            let key = try FolderPreferences.key(source: ResourceID.importedSource, directory: "probe")
            return ThemeRules.selection(theme, dark: true) == 21 && ThemeRules.selection(theme, dark: false) == 22 && key.hasSuffix(":probe")
        case .webDAVParser:
            let xml = "<d:multistatus xmlns:d=\"DAV:\"><d:response><d:href>/probe.txt</d:href><d:propstat><d:prop><d:getcontentlength>5</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"
            return try WebDAVParser.parse(Data(xml.utf8), base: URL(string: "https://probe.invalid/")!).first?.size == 5
        case .mediaCatalog:
            let json = #"{"MediaContainer":{"Metadata":[{"ratingKey":"1","key":"/library/metadata/1","type":"track","title":"Probe"}]}}"#
            return try ServerCatalogParser.plex(Data(json.utf8)).entries.first?.kind == .audio
        case .rangeRules: return try PlaybackHTTPRules.range("bytes=10-19", size: 30) == 10..<20
        case .cueParser:
            let text = "FILE \"probe.flac\" WAVE\n TRACK 01 AUDIO\n TITLE \"Probe\"\n INDEX 01 00:00:00\n TRACK 02 AUDIO\n INDEX 01 00:02:00"
            return try PlaylistParser.parse(Data(text.utf8), filename: "probe.cue").entries.count == 2
        case .subtitleParser:
            return try SubtitleParser.parse(Data("1\n00:00:01,000 --> 00:00:02,000\nProbe\n".utf8), filename: "probe.srt").cues.count == 1
        case .backupCrypto:
            let key = try BackupCrypto.derive("Offline-Probe-4!", salt: Data(repeating: 7, count: 16))
            let plain = Data("Offline probe".utf8), aad = Data("probe-v1".utf8)
            let box = try BackupCrypto.seal(plain, key: key, aad: aad)
            guard try BackupCrypto.open(box, key: key, aad: aad) == plain else { return false }
            var corrupt = box; corrupt[corrupt.count - 1] ^= 1
            do { _ = try BackupCrypto.open(corrupt, key: key, aad: aad); return false } catch { return true }
        case .migration:
            let book = Book(id: ResourceID.importedSource, title: "Probe", kind: .text, sourceName: "probe.txt", fingerprint: "probe", pageCount: 2, imported: Date(timeIntervalSince1970: 0))
            let catalog = try MigrationRules.catalog(CatalogSnapshot(), books: [book], includeHistory: true)
            let repeated = try MigrationRules.catalog(catalog, books: [book], includeHistory: true)
            return catalog.progress.count == 1 && repeated == catalog
        default: return false
        }
    }
}
