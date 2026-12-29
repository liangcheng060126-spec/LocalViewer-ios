import Foundation

enum PlaybackHTTPRules {
    static func range(_ header: String?, size: Int64) throws -> Range<Int64>? {
        guard let header = header else { return nil }
        guard size > 0, header.hasPrefix("bytes="), header.count <= 64, !header.contains(",") else { throw NetworkFailure.rangeUnsupported }
        let parts = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { throw NetworkFailure.rangeUnsupported }
        let start: Int64, end: Int64
        if parts[0].isEmpty, let length = Int64(parts[1]), length > 0 { start = max(0, size - length); end = size }
        else {
            guard let lower = Int64(parts[0]), lower >= 0 else { throw NetworkFailure.rangeUnsupported }
            start = lower
            if parts[1].isEmpty { end = size }
            else { guard let upper = Int64(parts[1]), upper >= lower, upper < Int64.max else { throw NetworkFailure.rangeUnsupported }; end = min(size, upper + 1) }
        }
        guard start < end else { throw NetworkFailure.rangeUnsupported }
        return start..<end
    }
    static func validForwardRange(_ value: String) -> Bool {
        value.count <= 64 && value.range(of: "^bytes=([0-9]+-[0-9]*|-[0-9]+)$", options: .regularExpression) != nil
    }
}
