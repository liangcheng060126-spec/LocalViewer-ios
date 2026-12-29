import Foundation

struct SubtitleCue: Equatable { var start: Int64; var end: Int64; var text: String }
struct SubtitleDocument {
    var cues: [SubtitleCue]
    func text(at milliseconds: Int64, offset: Int64 = 0) -> String {
        // Offsets are bounded to avoid integer overflow from imported preferences.
        let time = max(0, milliseconds) - min(3_600_000, max(-3_600_000, offset))
        return cues.filter { $0.start <= time && time < $0.end }.prefix(8).map(\.text).joined(separator: "\n")
    }
}
enum SubtitleParser {
    static func parse(_ data: Data, filename: String, charset: TextCharset = .automatic) throws -> SubtitleDocument {
        guard data.count <= 8 * 1024 * 1024 else { throw DocumentError.tooLarge }
        let text = try TextDecoder.decode(data, preferred: charset).text
        let suffix = (filename as NSString).pathExtension.lowercased()
        if suffix == "ass" || suffix == "ssa" { return try ass(text) }
        var cues: [SubtitleCue] = [], timing: (Int64, Int64)?, body: [String] = [], skippingNote = false
        func flush() {
            if let timing = timing, !body.isEmpty { cues.append(SubtitleCue(start: timing.0, end: timing.1, text: clean(body.joined(separator: "\n")))) }
            timing = nil; body = []
        }
        for line in text.components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { skippingNote = false }
            if line == "NOTE" || line.hasPrefix("NOTE ") { flush(); skippingNote = true; continue }
            if skippingNote { continue }
            if line.contains("-->") {
                flush()
                let split = line.components(separatedBy: "-->")
                guard split.count == 2, let endText = split[1].split(whereSeparator: \.isWhitespace).first else { throw DocumentError.corrupt }
                let start = try timestamp(split[0].trimmingCharacters(in: .whitespaces)), end = try timestamp(String(endText))
                guard end > start else { throw DocumentError.corrupt }
                timing = (start, end)
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty { flush() }
            else if timing != nil { body.append(line) }
            guard cues.count <= 50_000 else { throw DocumentError.tooLarge }
        }
        flush(); return SubtitleDocument(cues: cues.sorted { $0.start < $1.start })
    }
    static func timestamp(_ raw: String) throws -> Int64 {
        let values = raw.replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false)
        guard values.count == 2 || values.count == 3, let minutes = Int64(values[values.count - 2]), (0..<60).contains(minutes),
              let seconds = Double(values.last!), seconds.isFinite, seconds >= 0, seconds < 60 else { throw DocumentError.corrupt }
        let hours = values.count == 3 ? Int64(values[0]) : 0
        guard let hours = hours, (0...24_000).contains(hours) else { throw DocumentError.corrupt }
        return (hours * 3600 + minutes * 60) * 1000 + Int64((seconds * 1000).rounded())
    }
    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
    }
    private static func ass(_ text: String) throws -> SubtitleDocument {
        var fields = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"], cues: [SubtitleCue] = [], events = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { events = line.lowercased() == "[events]"; continue }
            guard events else { continue }
            if line.lowercased().hasPrefix("format:") { fields = line.dropFirst(7).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() } }
            if line.lowercased().hasPrefix("dialogue:") {
                guard fields.count >= 3, fields.last == "text", let si = fields.firstIndex(of: "start"), let ei = fields.firstIndex(of: "end") else { throw DocumentError.corrupt }
                let values = line.dropFirst(9).split(separator: ",", maxSplits: fields.count - 1, omittingEmptySubsequences: false).map(String.init)
                guard values.count == fields.count else { throw DocumentError.corrupt }
                let start = try timestamp(values[si].trimmingCharacters(in: .whitespaces)), end = try timestamp(values[ei].trimmingCharacters(in: .whitespaces))
                guard end > start else { throw DocumentError.corrupt }
                cues.append(SubtitleCue(start: start, end: end, text: clean(values.last!)))
            }
            guard cues.count <= 50_000 else { throw DocumentError.tooLarge }
        }
        return SubtitleDocument(cues: cues.sorted { $0.start < $1.start })
    }
}
