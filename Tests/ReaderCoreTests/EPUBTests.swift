import XCTest
@testable import ReaderCore

final class EPUBTests: XCTestCase {
    private func fixture(body: String = "<h1 id=\"start\">Chapter One</h1><p>Hello <em>world</em>.</p>", nav: Bool = true) -> [String: Data] {
        let container = "<container><rootfiles><rootfile full-path=\"OPS/book.opf\"/></rootfiles></container>"
        let metadata = "<metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>Book</dc:title><dc:creator>Writer</dc:creator></metadata>"
        let toc = nav ? "<item id=\"toc\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>" : "<item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>"
        let opf = "<package>\(metadata)<manifest><item id=\"one\" href=\"chapter.xhtml\" media-type=\"application/xhtml+xml\"/><item id=\"image\" href=\"images/p1.jpg\" media-type=\"image/jpeg\"/>\(toc)</manifest><spine toc=\"ncx\"><itemref idref=\"one\"/></spine></package>"
        return [
            "META-INF/container.xml": Data(container.utf8), "OPS/book.opf": Data(opf.utf8),
            "OPS/chapter.xhtml": Data("<html><head><title>One</title></head><body>\(body)</body></html>".utf8),
            "OPS/images/p1.jpg": Data([1, 2, 3]),
            "OPS/nav.xhtml": Data("<html xmlns:epub=\"http://www.idpf.org/2007/ops\"><body><nav epub:type=\"toc\"><ol><li><a href=\"chapter.xhtml#start\">Start</a></li></ol></nav></body></html>".utf8),
            "OPS/toc.ncx": Data("<ncx><navMap><navPoint id=\"one\"><navLabel><text>NCX Chapter</text></navLabel><content src=\"chapter.xhtml#start\"/></navPoint></navMap></ncx>".utf8)
        ]
    }
    private func parse(_ files: [String: Data]) throws -> EPUBDocument {
        try EPUBParser.parse(names: Set(files.keys)) { name in guard let data = files[name] else { throw DocumentError.corrupt }; return data }
    }
    func testTextSpineMetadataAndEmphasis() throws {
        let book = try parse(fixture())
        XCTAssertEqual(book.title, "Book"); XCTAssertEqual(book.author, "Writer"); XCTAssertEqual(book.chapters.count, 1)
        XCTAssertTrue(book.hasBodyText); XCTAssertTrue(book.chapters[0].markup.text.contains("Hello world."))
        XCTAssertTrue(book.chapters[0].markup.spans.contains(where: \.italic)); XCTAssertNotNil(book.chapters[0].markup.anchors["start"])
    }
    func testImageOnlyPath() throws {
        let book = try parse(fixture(body: "<img src=\"images/p1.jpg\"/>"))
        XCTAssertFalse(book.hasBodyText); XCTAssertEqual(book.imagePaths, ["OPS/images/p1.jpg"])
    }
    func testMixedTextImageOrderAndAnchors() throws {
        let book = try parse(fixture(body: "<p id=\"a\">Before</p><img src=\"images/p1.jpg\"/><p id=\"b\">After</p>"))
        let markup = book.chapters[0].markup
        XCTAssertTrue(book.hasBodyText); XCTAssertEqual(markup.images.count, 1)
        XCTAssertLessThan(try XCTUnwrap(markup.anchors["a"]), markup.images[0].offset)
        XCTAssertGreaterThan(try XCTUnwrap(markup.anchors["b"]), markup.images[0].offset)
    }
    func testEPUB3NavigationFragment() throws {
        let toc = try parse(fixture()).toc
        XCTAssertEqual(toc.first?.title, "Start"); XCTAssertEqual(toc.first?.path, "OPS/chapter.xhtml"); XCTAssertEqual(toc.first?.fragment, "start")
    }
    func testEPUB2NCX() throws { XCTAssertEqual(try parse(fixture(nav: false)).toc.first?.title, "NCX Chapter") }
    func testFallbackTOCFollowsSpine() throws {
        var files = fixture(); files["OPS/nav.xhtml"] = Data("<html><body/></html>".utf8)
        XCTAssertEqual(try parse(files).toc.first?.title, "One")
    }
    func testMissingAndDuplicateSpineRejected() {
        var files = fixture(); files["OPS/chapter.xhtml"] = nil; XCTAssertThrowsError(try parse(files))
        files = fixture(); files["OPS/book.opf"] = Data(String(decoding: files["OPS/book.opf"]!, as: UTF8.self).replacingOccurrences(of: "</spine>", with: "<itemref idref=\"one\"/></spine>").utf8)
        XCTAssertThrowsError(try parse(files))
    }
    func testDRMIsExplicitlyRejected() {
        var files = fixture(); files["META-INF/encryption.xml"] = Data()
        XCTAssertThrowsError(try parse(files)) { error in if case DocumentError.encrypted = error {} else { XCTFail("Expected encrypted") } }
    }
    func testRemoteAndTraversalImagesRejected() {
        for path in ["https://example.invalid/a.jpg", "../../../escape.jpg", "%2e%2e/%2e%2e/escape.jpg", "//example.invalid/a.jpg", "images%5cp1.jpg", "images/p1.jpg?secret=1"] { XCTAssertThrowsError(try parse(fixture(body: "<img src=\"\(path)\"/>")), path) }
    }
    func testUnmanifestedImageRejected() {
        var files = fixture(body: "<img src=\"missing.jpg\"/>"); files["OPS/missing.jpg"] = Data([1])
        XCTAssertThrowsError(try parse(files))
    }
    func testScriptAndRemoteLinksNeverBecomeExecutableContent() throws {
        let book = try parse(fixture(body: "<script>secret()</script><p>Visible</p><a href=\"https://example.invalid\">link</a>"))
        XCTAssertTrue(book.chapters[0].markup.text.contains("Visible")); XCTAssertFalse(book.chapters[0].markup.text.contains("secret")); XCTAssertTrue(book.imagePaths.isEmpty)
    }
    func testContainerPathEscapeRejected() {
        var files = fixture(); files["META-INF/container.xml"] = Data("<container><rootfile full-path=\"../escape.opf\"/></container>".utf8)
        XCTAssertThrowsError(try parse(files))
    }
    func testMalformedPackageAndDuplicateManifestIDRejected() {
        var files = fixture(); files["OPS/book.opf"] = Data("<package><manifest><item id=\"x\" href=\"chapter.xhtml\" media-type=\"application/xhtml+xml\"/><item id=\"x\" href=\"chapter.xhtml\" media-type=\"application/xhtml+xml\"/></manifest><spine/></package>".utf8)
        XCTAssertThrowsError(try parse(files))
        files["OPS/book.opf"] = Data("<broken>".utf8); XCTAssertThrowsError(try parse(files))
    }
    func testXMLRejectsDOCTYPEEntitiesUTF16AndDepth() {
        let hostile = "<!DOCTYPE html [<!ENTITY x SYSTEM 'file:///private/data'>]><html>&x;</html>"
        XCTAssertThrowsError(try SafeXML.parse(Data(hostile.utf8)))
        XCTAssertThrowsError(try SafeXML.parse(hostile.data(using: .utf16LittleEndian)!))
        let deep = String(repeating: "<x>", count: 66) + String(repeating: "</x>", count: 66)
        XCTAssertThrowsError(try SafeXML.parse(Data(deep.utf8)))
    }
    func testXMLByteCap() { XCTAssertThrowsError(try SafeXML.parse(Data(repeating: 32, count: SafeXML.maxBytes + 1))) }
    func testCancellationBeforeContainerAndDuringSpine() {
        let files = fixture()
        XCTAssertThrowsError(try EPUBParser.parse(names: Set(files.keys), isCancelled: { true }) { files[$0]! }) { XCTAssertTrue($0 is CancellationError) }
        var calls = 0
        XCTAssertThrowsError(try EPUBParser.parse(names: Set(files.keys), isCancelled: { calls += 1; return calls > 4 }) { files[$0]! }) { XCTAssertTrue($0 is CancellationError) }
    }
    func testImageAsDirectSpineItem() throws {
        var files = fixture(); let opf = String(decoding: files["OPS/book.opf"]!, as: UTF8.self)
        files["OPS/book.opf"] = Data(opf.replacingOccurrences(of: "<itemref idref=\"one\"/>", with: "<itemref idref=\"image\"/>").utf8)
        let document = try parse(files)
        XCTAssertFalse(document.hasBodyText); XCTAssertEqual(document.imagePaths, ["OPS/images/p1.jpg"])
    }
    func testRelativePathsStayInContainer() throws {
        XCTAssertEqual(try ArchivePath.resolve("../images/p1.jpg#one", relativeTo: "OPS/text/a.xhtml").path, "OPS/images/p1.jpg")
        XCTAssertEqual(try ArchivePath.resolve("#one", relativeTo: "OPS/a.xhtml").path, "OPS/a.xhtml")
        for path in ["../../../evil", "%252e%252e/evil", "/evil", "C:/evil", "a%00b"] { XCTAssertThrowsError(try ArchivePath.resolve(path, relativeTo: "OPS/a.xhtml")) }
    }
    func testMarkdownHeadingsKeepBodyAndFormatting() {
        let result = EbookMarkup.markdown("# Chapter\nBody **strong**\n![image](https://example.invalid/a.png)")
        XCTAssertTrue(result.text.hasPrefix("Chapter")); XCTAssertTrue(result.spans.first?.bold == true); XCTAssertTrue(result.images.isEmpty)
    }
    func testZIPIntegrationUsesExistingCRCBoundary() throws {
        let files = fixture(); let bytes = MultiZIPFixture.make(files)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".epub")
        defer { try? FileManager.default.removeItem(at: url) }
        try bytes.write(to: url)
        XCTAssertEqual(try EPUBParser.parse(ZIPReader(url: url)).title, "Book")
    }
}
enum MultiZIPFixture {
    static func make(_ files: [String: Data]) -> Data {
        var local = Data(), central = Data()
        func number(_ value: Int, _ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        for name in files.keys.sorted() {
            let bytes = files[name]!, encoded = Data(name.utf8), crc = Int(CRC32.checksum(bytes)), offset = local.count
            for (value, count) in [(0x04034B50, 4), (20, 2), (0, 8), (crc, 4), (bytes.count, 4), (bytes.count, 4), (encoded.count, 2), (0, 2)] { local += number(value, count) }
            local += encoded; local += bytes
            for (value, count) in [(0x02014B50, 4), (20, 2), (20, 2), (0, 8), (crc, 4), (bytes.count, 4), (bytes.count, 4), (encoded.count, 2), (0, 12), (offset, 4)] { central += number(value, count) }
            central += encoded
        }
        var ending = Data()
        for (value, count) in [(0x06054B50, 4), (0, 4), (files.count, 2), (files.count, 2), (central.count, 4), (local.count, 4), (0, 2)] { ending += number(value, count) }
        return local + central + ending
    }
}
