import XCTest
@testable import ReaderCore

final class TARTests: XCTestCase {
    private func fixture(name: String = "pages/1.jpg", type: UInt8 = 48, payload: Data = Data("image".utf8)) -> Data {
        var header = Data(repeating: 0, count: 512)
        func field(_ value: String, at offset: Int, length: Int) { let bytes = Array(value.utf8.prefix(length)); for (index, byte) in bytes.enumerated() { header[offset + index] = byte } }
        field(name, at: 0, length: 100)
        field(String(format: "%011o", payload.count), at: 124, length: 11)
        field("00000000001", at: 136, length: 11)
        for i in 148..<156 { header[i] = 32 }; header[156] = type
        let sum = header.reduce(0) { $0 + Int($1) }; field(String(format: "%06o", sum), at: 148, length: 6); header[154] = 0; header[155] = 32
        return header + payload + Data(repeating: 0, count: (512 - payload.count % 512) % 512) + Data(repeating: 0, count: 1024)
    }
    private func withArchive(_ data: Data, body: (URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tar")
        defer { try? FileManager.default.removeItem(at: url) }; try data.write(to: url); try body(url)
    }
    func testBoundedStoredMemberAndTimestamp() throws {
        try withArchive(fixture()) { url in let reader = try TARReader(url: url); XCTAssertEqual(reader.entries.count, 1); XCTAssertEqual(reader.entries[0].modified, 1); XCTAssertEqual(try reader.data(for: reader.entries[0]), Data("image".utf8)) }
    }
    func testTraversalAndLinksRejected() throws {
        for path in ["../evil", "/evil", "a\\evil", "a/../evil"] { try withArchive(fixture(name: path)) { XCTAssertThrowsError(try TARReader(url: $0)) } }
        for type in [UInt8(49), 50, 54, 120] { try withArchive(fixture(type: type)) { XCTAssertThrowsError(try TARReader(url: $0)) } }
    }
    func testChecksumAndTruncationRejected() throws {
        var bytes = fixture(); bytes[0] ^= 1
        try withArchive(bytes) { XCTAssertThrowsError(try TARReader(url: $0)) }
        try withArchive(Data(fixture().dropLast(513))) { XCTAssertThrowsError(try TARReader(url: $0)) }
    }
    func testDuplicateNamesRejectedBeforeExtraction() throws {
        let first = fixture(), second = fixture()
        try withArchive(Data(first.dropLast(1024)) + second) { XCTAssertThrowsError(try TARReader(url: $0)) }
    }
}
