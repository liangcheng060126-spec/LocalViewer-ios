import Foundation

struct PlaylistReference: Equatable {
    var path: String
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var track: Int = 0
    var startMilliseconds: Int64 = 0
    var endMilliseconds: Int64?
}
struct ParsedPlaylist {
    var entries: [PlaylistReference]
    var hls = false
}
enum PlaylistParser {
    static let maxBytes = 8 * 1024 * 1024
    static func parse(_ data: Data, filename: String, charset: TextCharset = .automatic) throws -> ParsedPlaylist {
        guard data.count <= maxBytes else { throw DocumentError.tooLarge }
        let text = try TextDecoder.decode(data, preferred: charset).text
        if (filename as NSString).pathExtension.lowercased() == "cue" { return ParsedPlaylist(entries: try CUEParser.parse(text)) }
        if text.contains("#EXT-X-") { return ParsedPlaylist(entries: [], hls: true) }
        var entries: [PlaylistReference] = [], title = ""
        if (filename as NSString).pathExtension.lowercased() == "pls" {
            var files: [Int: String] = [:], titles: [Int: String] = [:]
            for line in text.components(separatedBy: .newlines) {
                let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2 else { continue }
                let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
                let value = parts[1].trimmingCharacters(in: .whitespaces)
                if key.hasPrefix("file"), let number = Int(key.dropFirst(4)) { files[number] = value }
                if key.hasPrefix("title"), let number = Int(key.dropFirst(5)) { titles[number] = value }
            }
            entries = try files.keys.sorted().map { number in PlaylistReference(path: try safeReference(files[number]!), title: titles[number] ?? "") }
        } else {
            for raw in text.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty { continue }
                if line.hasPrefix("#EXTINF:") { title = line.firstIndex(of: ",").map { String(line[line.index(after: $0)...]) } ?? ""; continue }
                if line.hasPrefix("#") { continue }
                entries.append(PlaylistReference(path: try safeReference(line), title: title)); title = ""
                guard entries.count <= 20_000 else { throw DocumentError.tooLarge }
            }
        }
        guard entries.count <= 20_000 else { throw DocumentError.tooLarge }
        return ParsedPlaylist(entries: entries)
    }
    static func safeReference(_ raw: String) throws -> String {
        let path = raw.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !path.isEmpty, path.utf8.count <= 8192, !path.contains("\0") else { throw DocumentError.invalidPath }
        if let url = URL(string: path), let scheme = url.scheme {
            guard ["http", "https"].contains(scheme.lowercased()), url.host != nil, url.user == nil, url.password == nil else { throw DocumentError.invalidPath }
            return path
        }
        return try ResourceLocation.normalized(path.replacingOccurrences(of: "\\", with: "/"))
    }
}
enum CUEParser {
    static func parse(_ text: String) throws -> [PlaylistReference] {
        guard text.utf8.count <= PlaylistParser.maxBytes else { throw DocumentError.tooLarge }
        var file = "", album = "", artist = "", current: PlaylistReference?, result: [PlaylistReference] = [], indexed = false
        func flush() throws {
            if let current = current {
                guard indexed, !current.path.isEmpty else { throw DocumentError.corrupt }
                if let previous = result.last, previous.path == current.path {
                    guard current.startMilliseconds > previous.startMilliseconds else { throw DocumentError.corrupt }
                    result[result.count - 1].endMilliseconds = current.startMilliseconds
                }
                result.append(current)
            }
            current = nil; indexed = false
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard let command = parts.first else { continue }
            let tail = parts.count == 2 ? String(parts[1]) : ""
            func value(_ tail: String) -> String {
                if tail.hasPrefix("\""), let end = tail.dropFirst().firstIndex(of: "\"") { return String(tail[tail.index(after: tail.startIndex)..<end]) }
                return tail.trimmingCharacters(in: .whitespaces)
            }
            switch command.uppercased() {
            case "FILE":
                try flush()
                let candidate = tail.hasPrefix("\"") ? value(tail) : String(tail.split(maxSplits: 1, whereSeparator: \.isWhitespace).first ?? "")
                file = try PlaylistParser.safeReference(candidate)
                guard URL(string: file)?.scheme == nil else { throw DocumentError.invalidPath }
            case "TRACK":
                try flush()
                let fields = tail.split(whereSeparator: \.isWhitespace)
                guard fields.count == 2, fields[1].uppercased() == "AUDIO", let number = Int(fields[0]), number > 0, !file.isEmpty else { throw DocumentError.corrupt }
                current = PlaylistReference(path: file, artist: artist, album: album, track: number)
            case "TITLE": if current != nil { current?.title = value(tail) } else { album = value(tail) }
            case "PERFORMER": if current != nil { current?.artist = value(tail) } else { artist = value(tail) }
            case "INDEX":
                let fields = tail.split(whereSeparator: \.isWhitespace)
                if fields.first == "01" {
                    guard fields.count == 2, current != nil, !indexed else { throw DocumentError.corrupt }
                    current?.startMilliseconds = try milliseconds(String(fields[1])); indexed = true
                }
            default: break
            }
            guard result.count <= 20_000 else { throw DocumentError.tooLarge }
        }
        try flush(); return result
    }
    static func milliseconds(_ timestamp: String) throws -> Int64 {
        let values = timestamp.split(separator: ":", omittingEmptySubsequences: false).compactMap { Int64($0) }
        guard values.count == 3, values[0] >= 0, values[0] <= 1440 * 60, (0..<60).contains(values[1]), (0..<75).contains(values[2]) else { throw DocumentError.corrupt }
        return (values[0] * 60 + values[1]) * 1000 + values[2] * 1000 / 75
    }
}
