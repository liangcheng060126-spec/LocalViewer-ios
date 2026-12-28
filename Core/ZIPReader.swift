import Foundation
#if canImport(Compression)
import Compression
#endif

struct ZIPEntry: Equatable {
    let name: String
    let nameBytes: Data
    let flags: UInt16
    let method: UInt16
    let crc: UInt32
    let compressedSize: Int
    let size: Int
    let localOffset: UInt64
    var modified: Date? = nil
    var directory: Bool { name.hasSuffix("/") }
    var visible: Bool { !name.split(separator: "/").contains { $0.hasPrefix(".") || $0 == "__MACOSX" } }
}
final class ZIPReader {
    static let maxDirectory = 32 * 1024 * 1024
    static let maxEntries = 50_000
    static let maxPage = 128 * 1024 * 1024
    let url: URL
    private(set) var entries: [ZIPEntry] = []
    private var centralOffset: UInt64 = 0
    private let length: UInt64
    init(url: URL) throws {
        self.url = url
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        length = try handle.seekToEnd()
        guard length >= 22 else { throw DocumentError.corrupt }
        let tailSize = Int(min(length, 65_557))
        let tail = try Self.read(handle, offset: length - UInt64(tailSize), count: tailSize, bound: length)
        var end: Int?
        for i in stride(from: tail.count - 22, through: 0, by: -1) {
            if tail.u32(i) == 0x06054B50, i + 22 + Int(tail.u16(i + 20)) == tail.count { end = i; break }
        }
        guard let e = end else { throw DocumentError.corrupt }
        guard tail.u16(e + 4) == 0, tail.u16(e + 6) == 0, tail.u16(e + 8) == tail.u16(e + 10) else { throw DocumentError.unsupported }
        let count = Int(tail.u16(e + 10)); let directorySize = Int(tail.u32(e + 12))
        centralOffset = UInt64(tail.u32(e + 16))
        guard count != 0xFFFF, directorySize != Int(UInt32.max), centralOffset != UInt64(UInt32.max) else { throw DocumentError.unsupported }
        guard count <= Self.maxEntries, directorySize <= Self.maxDirectory else { throw DocumentError.tooLarge }
        let endOffset = length - UInt64(tailSize) + UInt64(e)
        guard centralOffset <= endOffset, UInt64(directorySize) == endOffset - centralOffset else { throw DocumentError.corrupt }
        let directory = try Self.read(handle, offset: centralOffset, count: directorySize, bound: length)
        var cursor = 0; var names = Set<String>(); var offsets = Set<UInt64>(); var total: UInt64 = 0
        for _ in 0..<count {
            guard cursor <= directory.count - 46, directory.u32(cursor) == 0x02014B50 else { throw DocumentError.corrupt }
            let flags = directory.u16(cursor + 8); let method = directory.u16(cursor + 10)
            guard flags & 0x2041 == 0 else { throw DocumentError.encrypted }
            guard method == 0 || method == 8 else { throw DocumentError.unsupported }
            let compressed = directory.u32(cursor + 20); let size = directory.u32(cursor + 24)
            let nameLength = Int(directory.u16(cursor + 28)); let extraLength = Int(directory.u16(cursor + 30)); let commentLength = Int(directory.u16(cursor + 32))
            let offset = UInt64(directory.u32(cursor + 42))
            guard compressed != UInt32.max, size != UInt32.max, offset != UInt64(UInt32.max), directory.u16(cursor + 34) == 0 else { throw DocumentError.unsupported }
            let recordSize = 46 + nameLength + extraLength + commentLength
            guard recordSize <= directory.count - cursor, nameLength > 0 else { throw DocumentError.corrupt }
            let bytes = directory.subdata(in: cursor + 46..<cursor + 46 + nameLength)
            // ZIP UTF-8 is honored; legacy names use a stable single-byte fallback, never filesystem extraction.
            guard let name = String(data: bytes, encoding: .utf8) ?? (flags & 0x800 == 0 ? String(data: bytes, encoding: .isoLatin1) : nil) else { throw DocumentError.corrupt }
            try Self.validatePath(name)
            let canonical = name.precomposedStringWithCanonicalMapping.lowercased()
            guard names.insert(canonical).inserted, offsets.insert(offset).inserted else { throw DocumentError.conflict }
            let mode = directory.u32(cursor + 38) >> 16
            guard mode & 0xF000 != 0xA000 else { throw DocumentError.invalidPath }
            guard size <= UInt32(Self.maxPage), compressed <= UInt32(Self.maxPage) else { throw DocumentError.tooLarge }
            guard size == 0 || compressed > 0, UInt64(size) <= max(1, UInt64(compressed)) * 1000 else { throw DocumentError.tooLarge }
            total += UInt64(size)
            guard total <= 8 * 1024 * 1024 * 1024 else { throw DocumentError.tooLarge }
            var extra = cursor + 46 + nameLength
            let extraEnd = extra + extraLength
            while extra < extraEnd {
                guard extra + 4 <= extraEnd else { throw DocumentError.corrupt }
                let tag = directory.u16(extra); let n = Int(directory.u16(extra + 2))
                guard tag != 1 else { throw DocumentError.unsupported }
                guard n <= extraEnd - extra - 4 else { throw DocumentError.corrupt }
                extra += 4 + n
            }
            var entry = ZIPEntry(name: name, nameBytes: bytes, flags: flags, method: method, crc: directory.u32(cursor + 16), compressedSize: Int(compressed), size: Int(size), localOffset: offset)
            let date = directory.u16(cursor + 14), time = directory.u16(cursor + 12)
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            entry.modified = calendar.date(from: DateComponents(year: 1980 + Int(date >> 9), month: Int((date >> 5) & 15), day: Int(date & 31), hour: Int(time >> 11), minute: Int((time >> 5) & 63), second: Int(time & 31) * 2))
            // Validate every local header now, including entries that will never be rendered.
            _ = try dataStart(entry, handle: handle)
            entries.append(entry)
            cursor += recordSize
        }
        guard cursor == directory.count else { throw DocumentError.corrupt }
        // Local records cannot overlap another record's payload or header.
        let ordered = entries.sorted { $0.localOffset < $1.localOffset }
        for i in ordered.indices {
            let start = try dataStart(ordered[i], handle: handle)
            let bound = i + 1 < ordered.count ? ordered[i + 1].localOffset : centralOffset
            let end = start + UInt64(ordered[i].compressedSize)
            guard end <= bound else { throw DocumentError.corrupt }
            if ordered[i].flags & 8 != 0 {
                try validateDescriptor(ordered[i], handle: handle, offset: end, bound: bound)
            }
        }
    }
    static func validatePath(_ name: String) throws {
        guard !name.hasPrefix("/"), !name.contains("\\"), !name.contains(":"), !name.contains("\0") else { throw DocumentError.invalidPath }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(".."), !parts.contains("."), !parts.dropLast().contains("") else { throw DocumentError.invalidPath }
    }
    private func dataStart(_ entry: ZIPEntry, handle: FileHandle) throws -> UInt64 {
        let local = try Self.read(handle, offset: entry.localOffset, count: 30, bound: centralOffset)
        guard local.u32(0) == 0x04034B50, local.u16(6) == entry.flags, local.u16(8) == entry.method else { throw DocumentError.corrupt }
        let nameSize = Int(local.u16(26)); let extraSize = Int(local.u16(28))
        let name = try Self.read(handle, offset: entry.localOffset + 30, count: nameSize, bound: centralOffset)
        guard name == entry.nameBytes else { throw DocumentError.corrupt }
        if entry.flags & 8 == 0 {
            guard local.u32(14) == entry.crc, Int(local.u32(18)) == entry.compressedSize, Int(local.u32(22)) == entry.size else { throw DocumentError.corrupt }
        }
        let start = entry.localOffset + 30 + UInt64(nameSize + extraSize)
        guard start <= centralOffset, UInt64(entry.compressedSize) <= centralOffset - start else { throw DocumentError.corrupt }
        return start
    }
    func data(for entry: ZIPEntry, limit: Int = ZIPReader.maxPage) throws -> Data {
        guard entries.contains(entry), !entry.directory else { throw DocumentError.corrupt }
        guard entry.size <= limit, limit <= Self.maxPage else { throw DocumentError.tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let start = try dataStart(entry, handle: handle)
        var result: Data
        if entry.method == 0 {
            guard entry.size == entry.compressedSize else { throw DocumentError.corrupt }
            result = try Self.read(handle, offset: start, count: entry.size, bound: centralOffset)
        } else {
            result = try inflate(handle: handle, start: start, entry: entry, limit: limit)
        }
        guard result.count == entry.size, CRC32.checksum(result) == entry.crc else { throw DocumentError.corrupt }
        return result
    }
    private func validateDescriptor(_ entry: ZIPEntry, handle: FileHandle, offset: UInt64, bound: UInt64) throws {
        let first = try Self.read(handle, offset: offset, count: 12, bound: bound)
        // CRC may itself equal the optional signature. Accept either unambiguous
        // complete layout, without reading across the next local record.
        if first.u32(0) == entry.crc, Int(first.u32(4)) == entry.compressedSize, Int(first.u32(8)) == entry.size { return }
        guard first.u32(0) == 0x08074B50 else { throw DocumentError.corrupt }
        let signed = try Self.read(handle, offset: offset, count: 16, bound: bound)
        guard signed.u32(4) == entry.crc, Int(signed.u32(8)) == entry.compressedSize, Int(signed.u32(12)) == entry.size else { throw DocumentError.corrupt }
    }
    private func inflate(handle: FileHandle, start: UInt64, entry: ZIPEntry, limit: Int) throws -> Data {
        #if canImport(Compression)
        let output = UnsafeMutablePointer<UInt8>.allocate(capacity: 65_536)
        defer { output.deallocate() }
        var stream = compression_stream(dst_ptr: output, dst_size: 65_536, src_ptr: UnsafePointer(output), src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) != COMPRESSION_STATUS_ERROR else { throw DocumentError.corrupt }
        defer { compression_stream_destroy(&stream) }
        var result = Data(); result.reserveCapacity(min(entry.size, 1024 * 1024))
        var readCount = 0; var ended = false
        while readCount < entry.compressedSize {
            let count = min(65_536, entry.compressedSize - readCount)
            let chunk = try Self.read(handle, offset: start + UInt64(readCount), count: count, bound: centralOffset)
            readCount += count
            try chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                guard let input = raw.bindMemory(to: UInt8.self).baseAddress else { throw DocumentError.corrupt }
                stream.src_ptr = input; stream.src_size = count
                defer {
                    stream.src_ptr = UnsafePointer(output)
                    stream.src_size = 0
                }
                repeat {
                    stream.dst_ptr = output; stream.dst_size = 65_536
                    let before = stream.src_size
                    let flags = readCount == entry.compressedSize ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
                    let status = compression_stream_process(&stream, flags)
                    let produced = 65_536 - stream.dst_size
                    guard status != COMPRESSION_STATUS_ERROR, produced <= limit - result.count, produced <= entry.size - result.count else { throw DocumentError.corrupt }
                    result.append(output, count: produced)
                    if status == COMPRESSION_STATUS_END {
                        guard stream.src_size == 0, readCount == entry.compressedSize else { throw DocumentError.corrupt }
                        ended = true; break
                    }
                    guard produced > 0 || stream.src_size < before else { throw DocumentError.corrupt }
                    if stream.src_size == 0 {
                        // An intermediate chunk needs fresh input, even if output
                        // was exactly full. Only the final chunk may be drained.
                        if readCount < entry.compressedSize { break }
                        if stream.dst_size > 0 { throw DocumentError.corrupt }
                    }
                } while true
            }
            if ended { break }
        }
        guard ended else { throw DocumentError.corrupt }
        return result
        #else
        throw DocumentError.unsupported
        #endif
    }
    private static func read(_ handle: FileHandle, offset: UInt64, count: Int, bound: UInt64) throws -> Data {
        guard count >= 0, offset <= bound, UInt64(count) <= bound - offset else { throw DocumentError.corrupt }
        try handle.seek(toOffset: offset)
        guard let data = try handle.read(upToCount: count), data.count == count else {
            if count == 0 { return Data() }; throw DocumentError.corrupt
        }
        return data
    }
}
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { value in
        var c = UInt32(value)
        for _ in 0..<8 { c = c & 1 == 0 ? c >> 1 : 0xEDB88320 ^ (c >> 1) }
        return c
    }
    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 255)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }
}
private extension Data {
    func u16(_ i: Int) -> UInt16 { UInt16(self[i]) | UInt16(self[i + 1]) << 8 }
    func u32(_ i: Int) -> UInt32 { UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24 }
}
