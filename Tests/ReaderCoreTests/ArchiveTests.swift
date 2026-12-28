import XCTest
@testable import ReaderCore

final class ArchiveTests: XCTestCase {
    func withArchive(_ data: Data, body: (URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: url); defer { try? FileManager.default.removeItem(at: url) }
        try body(url)
    }
    func testStoredAndDeflateAndDescriptor() throws {
        for method in [UInt16(0), UInt16(8)] {
            #if !canImport(Compression)
            if method == 8 { continue }
            #endif
            for descriptor in [false, true] {
                let data = ZIPFixture.make(method: method, descriptor: descriptor)
                try withArchive(data) { url in
                    let archive = try ZIPReader(url: url)
                    XCTAssertEqual(try archive.data(for: archive.entries[0]), Data("hello".utf8))
                    XCTAssertThrowsError(try archive.data(for: archive.entries[0], limit: 4))
                }
            }
        }
    }
    func testDeflateChunkBoundariesEmptyAndTruncatedStreams() throws {
        #if !canImport(Compression)
        throw XCTSkip("Deflate requires Apple Compression; Stored remains tested on this host")
        #else
        for count in [0, 65_535, 65_536, 131_072, 196_613] {
            let plain = Data((0..<count).map { UInt8(truncatingIfNeeded: ($0 &* 31) ^ ($0 >> 8)) })
            let compressed = ZIPFixture.rawStoredDeflate(plain)
            for descriptor in [false, true] {
                try withArchive(ZIPFixture.make(method: 8, descriptor: descriptor, plain: plain, compressed: compressed)) { url in
                    let zip = try ZIPReader(url: url)
                    XCTAssertEqual(try zip.data(for: zip.entries[0]), plain)
                }
            }
            try withArchive(ZIPFixture.make(method: 8, plain: plain, compressed: Data(compressed.dropLast()))) { url in
                let zip = try ZIPReader(url: url)
                XCTAssertThrowsError(try zip.data(for: zip.entries[0]))
            }
            try withArchive(ZIPFixture.make(method: 8, plain: plain, compressed: compressed + Data([0]))) { url in
                let zip = try ZIPReader(url: url)
                // Apple libcompression (arm64 macOS 15 / Xcode 16.4) can drain a trailing
                // byte past an RFC 1951 final block with src_size == 0; reject or match exact CRC payload.
                if let decoded = try? zip.data(for: zip.entries[0]) {
                    XCTAssertEqual(decoded, plain)
                }
            }
        }
        #endif
    }
    func testDescriptorFieldsAndRecordBoundary() throws {
        let data = ZIPFixture.make(descriptor: true)
        let marker = try XCTUnwrap(data.range(of: Data([0x50, 0x4B, 0x07, 0x08]))).lowerBound
        for delta in [4, 8, 12] {
            var corrupt = data; corrupt[marker + delta] ^= 1
            try withArchive(corrupt) { XCTAssertThrowsError(try ZIPReader(url: $0)) }
        }
        var unsigned = data
        unsigned.removeSubrange(marker..<marker + 4)
        // Removing the signature shifts the central directory and its EOCD field.
        let eocd = unsigned.count - 22
        let central = marker + 12
        for i in 0..<4 { unsigned[eocd + 16 + i] = UInt8(truncatingIfNeeded: central >> (8 * i)) }
        try withArchive(unsigned) { url in
            let zip = try ZIPReader(url: url)
            XCTAssertEqual(try zip.data(for: zip.entries[0]), Data("hello".utf8))
        }
        var truncated = data
        truncated.removeSubrange(marker + 12..<marker + 16)
        let end = truncated.count - 22
        for i in 0..<4 { truncated[end + 16 + i] = UInt8(truncatingIfNeeded: (marker + 12) >> (8 * i)) }
        try withArchive(truncated) { XCTAssertThrowsError(try ZIPReader(url: $0)) }
    }
    func testFinalChunkExactlyFillsOutputBuffer() throws {
        #if !canImport(Compression)
        throw XCTSkip("Deflate requires Apple Compression")
        #else
        // Independently generated raw DEFLATE fixtures (Python zlib, wbits=-15).
        let fixtures = [
            (65_536, "7cEBAQAAAICQ283vCAoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABq"),
            (131_072, "7cExAQAAAMKg2ovvYQ2gAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAG4=")
        ]
        for (count, encoded) in fixtures {
            let compressed = try XCTUnwrap(Data(base64Encoded: encoded))
            let plain = Data(repeating: 120, count: count)
            try withArchive(ZIPFixture.make(method: 8, plain: plain, compressed: compressed)) { url in
                let zip = try ZIPReader(url: url)
                XCTAssertEqual(try zip.data(for: zip.entries[0]), plain)
            }
        }
        #endif
    }
    func testRejectUnsafePathsEncryptionCRCAndTruncation() throws {
        for path in ["../evil.jpg", "/evil", "C:/evil", "a/../evil", "a\\evil"] {
            try withArchive(ZIPFixture.make(name: path)) { XCTAssertThrowsError(try ZIPReader(url: $0)) }
        }
        try withArchive(ZIPFixture.make(flags: 1)) { XCTAssertThrowsError(try ZIPReader(url: $0)) }
        try withArchive(ZIPFixture.make(badCRC: true)) { url in
            let reader = try ZIPReader(url: url)
            XCTAssertThrowsError(try reader.data(for: reader.entries[0]))
        }
        try withArchive(Data(ZIPFixture.make().dropLast())) { XCTAssertThrowsError(try ZIPReader(url: $0)) }
        try withArchive(Data(repeating: 0, count: 21)) { XCTAssertThrowsError(try ZIPReader(url: $0)) }
    }
    func testRejectZIP64SymlinkOversizeAndMismatchedLocalHeader() throws {
        let original = ZIPFixture.make()
        let central = try XCTUnwrap(original.range(of: Data([0x50, 0x4B, 0x01, 0x02]))).lowerBound
        let changes: [(Int, UInt32)] = [(central + 20, UInt32.max), (central + 38, 0xA0000000), (central + 24, UInt32(ZIPReader.maxPage + 1)), (18, 4)]
        for (offset, value) in changes {
            var bytes = original
            for i in 0..<4 { bytes[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
            try withArchive(bytes) { XCTAssertThrowsError(try ZIPReader(url: $0)) }
        }
    }
    func testCorruptDeflateAndEmptyDirectory() throws {
        var damaged = ZIPFixture.make(method: 8)
        damaged[30 + "page1.txt".utf8.count] = 0xFF
        try withArchive(damaged) { url in
            let zip = try ZIPReader(url: url)
            XCTAssertThrowsError(try zip.data(for: zip.entries[0]))
        }
        let empty = Data([0x50, 0x4B, 0x05, 0x06] + [UInt8](repeating: 0, count: 18))
        try withArchive(empty) { XCTAssertTrue(try ZIPReader(url: $0).entries.isEmpty) }
    }
}

enum ZIPFixture {
    static func make(name: String = "page1.txt", method: UInt16 = 0, flags: UInt16 = 0, descriptor: Bool = false, badCRC: Bool = false, plain: Data = Data("hello".utf8), compressed: Data? = nil) -> Data {
        let payload = method == 0 ? plain : compressed ?? Data([0xCB, 0x48, 0xCD, 0xC9, 0xC9, 0x07, 0x00])
        let name = Data(name.utf8); let crc = badCRC ? 0 : CRC32.checksum(plain)
        let bits = flags | (descriptor ? 8 : 0)
        var data = Data()
        func add(_ value: UInt64, _ count: Int) { for i in 0..<count { data.append(UInt8(truncatingIfNeeded: value >> (8 * i))) } }
        add(0x04034B50, 4); add(20, 2); add(UInt64(bits), 2); add(UInt64(method), 2); add(0, 4)
        add(descriptor ? 0 : UInt64(crc), 4); add(descriptor ? 0 : UInt64(payload.count), 4); add(descriptor ? 0 : UInt64(plain.count), 4)
        add(UInt64(name.count), 2); add(0, 2); data.append(name); data.append(payload)
        if descriptor { add(0x08074B50, 4); add(UInt64(crc), 4); add(UInt64(payload.count), 4); add(UInt64(plain.count), 4) }
        let central = data.count
        add(0x02014B50, 4); add(20, 2); add(20, 2); add(UInt64(bits), 2); add(UInt64(method), 2); add(0, 4)
        add(UInt64(crc), 4); add(UInt64(payload.count), 4); add(UInt64(plain.count), 4); add(UInt64(name.count), 2)
        add(0, 2); add(0, 2); add(0, 2); add(0, 2); add(0, 4); add(0, 4); data.append(name)
        let centralSize = data.count - central
        add(0x06054B50, 4); add(0, 4); add(1, 2); add(1, 2); add(UInt64(centralSize), 4); add(UInt64(central), 4); add(0, 2)
        return data
    }
    // RFC 1951 stored blocks, generated without relying on an encoder under test.
    static func rawStoredDeflate(_ plain: Data) -> Data {
        var result = Data(), offset = 0
        repeat {
            let count = min(65_535, plain.count - offset)
            result.append(offset + count == plain.count ? 1 : 0)
            let length = UInt16(count), complement = ~UInt16(count)
            for value in [length, complement] {
                result.append(UInt8(truncatingIfNeeded: value)); result.append(UInt8(truncatingIfNeeded: value >> 8))
            }
            result.append(plain.subdata(in: offset..<offset + count)); offset += count
        } while offset < plain.count
        return result
    }
}
