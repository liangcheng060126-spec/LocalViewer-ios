import Foundation

enum HTTPRangeRules {
    static let chunkSize: Int64 = 1024 * 1024
    static func header(_ range: Range<Int64>) throws -> String {
        guard range.lowerBound >= 0, range.upperBound > range.lowerBound,
              range.upperBound - range.lowerBound <= 8 * 1024 * 1024 else { throw NetworkFailure.malformed }
        return "bytes=\(range.lowerBound)-\(range.upperBound - 1)"
    }
    static func validate(status: Int, contentRange: String?, requested: Range<Int64>, count: Int, total: Int64?, validator: String?, expected: String?) throws {
        guard expected == nil || validator == expected else { throw NetworkFailure.changed }
        guard status == 206 else {
            if status == 200 { throw NetworkFailure.rangeUnsupported }
            throw NetworkFailure.http(status)
        }
        guard let value = contentRange, value.hasPrefix("bytes ") else { throw NetworkFailure.malformed }
        let parts = value.dropFirst(6).split(separator: "/")
        guard parts.count == 2 else { throw NetworkFailure.malformed }
        let bounds = parts[0].split(separator: "-")
        guard bounds.count == 2, let start = Int64(bounds[0]), let end = Int64(bounds[1]), let length = Int64(parts[1]),
              start == requested.lowerBound, end >= start, end < requested.upperBound, length > end,
              end + 1 == min(requested.upperBound, length), count == Int(end - start + 1),
              total == nil || total == length else { throw NetworkFailure.changed }
    }
}

struct DigestChallenge: Equatable {
    let realm: String
    let nonce: String
    let algorithm: String
    let qop: [String]
    static func parse(_ input: String) throws -> Self {
        guard input.lowercased().hasPrefix("digest "), input.utf8.count < 16_384 else { throw NetworkFailure.malformed }
        var fields: [String: String] = [:]; var key = ""; var value = ""; var readingValue = false; var quoted = false; var escaped = false
        func commit() throws {
            let name = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !name.isEmpty, readingValue, fields[name] == nil, !quoted else { throw NetworkFailure.malformed }
            fields[name] = value.trimmingCharacters(in: .whitespacesAndNewlines)
            key = ""; value = ""; readingValue = false
        }
        for char in input.dropFirst(7) {
            if escaped { value.append(char); escaped = false; continue }
            if char == "\\", quoted { escaped = true; continue }
            if char == "\"", readingValue { quoted.toggle(); continue }
            if char == ",", !quoted { try commit(); continue }
            if char == "=", !readingValue { readingValue = true; continue }
            if readingValue { value.append(char) } else { key.append(char) }
        }
        guard !escaped else { throw NetworkFailure.malformed }; try commit()
        guard let realm = fields["realm"], let nonce = fields["nonce"], !nonce.isEmpty else { throw NetworkFailure.malformed }
        return Self(realm: realm, nonce: nonce, algorithm: fields["algorithm"] ?? "MD5", qop: (fields["qop"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }
}
