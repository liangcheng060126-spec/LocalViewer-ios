import Foundation

struct TAREntry: Equatable { let name: String; let offset: UInt64; let size: Int; let directory: Bool; var modified: UInt64 = 0 }
final class TARReader {
    let url: URL
    private(set) var entries: [TAREntry] = []
    init(url: URL) throws {
        self.url = url
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        guard length <= 8 * 1024 * 1024 * 1024 else { throw DocumentError.tooLarge }
        var offset: UInt64 = 0, names = Set<String>()
        func string(_ data: Data, _ range: Range<Int>) throws -> String {
            let value = data.subdata(in: range).prefix(while: { $0 != 0 })
            guard let result = String(data: Data(value), encoding: .utf8) else { throw DocumentError.corrupt }
            return result
        }
        func octal(_ data: Data, _ range: Range<Int>) throws -> UInt64 {
            let value = try string(data, range).trimmingCharacters(in: .whitespaces)
            guard value.allSatisfy({ ("0"..."7").contains(String($0)) }), let number = UInt64(value.isEmpty ? "0" : value, radix: 8) else { throw DocumentError.corrupt }
            return number
        }
        while offset + 512 <= length {
            try handle.seek(toOffset: offset)
            guard let header = try handle.read(upToCount: 512), header.count == 512 else { throw DocumentError.corrupt }
            if header.allSatisfy({ $0 == 0 }) {
                guard offset + 1024 <= length, let next = try handle.read(upToCount: 512), next.count == 512, next.allSatisfy({ $0 == 0 }) else { throw DocumentError.corrupt }
                return
            }
            let sum = header.enumerated().reduce(UInt64(0)) { $0 + UInt64((148..<156).contains($1.offset) ? 32 : $1.element) }
            guard sum == (try octal(header, 148..<156)) else { throw DocumentError.corrupt }
            let prefix = try string(header, 345..<500), name = try string(header, 0..<100)
            let full = prefix.isEmpty ? name : prefix + "/" + name
            try ZIPReader.validatePath(full)
            guard !full.isEmpty, names.insert(full.precomposedStringWithCanonicalMapping.lowercased()).inserted else { throw DocumentError.conflict }
            let type = header[156]
            guard type == 0 || type == 48 || type == 53 else { throw DocumentError.unsupported }
            let size = try octal(header, 124..<136)
            guard size <= UInt64(ZIPReader.maxPage), offset + 512 <= length, size <= length - offset - 512, entries.count < ZIPReader.maxEntries else { throw DocumentError.tooLarge }
            entries.append(TAREntry(name: full, offset: offset + 512, size: Int(size), directory: type == 53, modified: try octal(header, 136..<148)))
            offset += 512 + ((size + 511) / 512) * 512
        }
        throw DocumentError.corrupt
    }
    func data(for entry: TAREntry) throws -> Data {
        guard entries.contains(entry), !entry.directory else { throw DocumentError.corrupt }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: entry.offset)
        guard let bytes = try handle.read(upToCount: entry.size), bytes.count == entry.size else { throw DocumentError.corrupt }
        return bytes
    }
}
