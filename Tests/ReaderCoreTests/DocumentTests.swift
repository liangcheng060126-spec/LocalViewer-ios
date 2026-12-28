import XCTest
@testable import ReaderCore

final class DocumentTests: XCTestCase {
    func testChapterVocabularyAndOffsets() throws {
        let source = "\u{FEFF}开头正文\r\n第一卷 开始\n第壹章 标题\n正文正文正文\n後記\n尾声正文\n## Markdown\n内容\u{000C}保留文字\nChapter IV End\nEnd"
        let document = try ChapterParser.parse(source)
        XCTAssertEqual(document.chapters.map(\.title), ["第一卷 开始", "第壹章 标题", "後記", "Markdown", "Chapter IV End"])
        XCTAssertEqual(document.chapters[1].depth, 1)
        XCTAssertEqual(document.chapters[2].depth, 0)
        XCTAssertTrue(document.text.contains("保留文字"))
        for entry in document.chapters { XCTAssertLessThan(entry.offset, document.text.utf16.count) }
    }
    func testPrintedContentsFoldWithoutTextLoss() throws {
        let source = "目录\n第一章 开始\n第二章 继续\n第三章 结束\n\n第一章 开始\n" + Array(repeating: "正文", count: 100).joined()
        let result = try ChapterParser.parse(source)
        XCTAssertEqual(result.chapters.count, 2)
        XCTAssertEqual(result.text, source)
    }
    func testEncodingAndTruncatedSample() throws {
        let text = "第一章 中文測試\n正文。"
        for charset in [TextCharset.utf8, .utf16LE, .utf16BE, .gb18030, .gbk, .big5] {
            guard let encoding = charset.encoding, let bytes = text.data(using: encoding) else {
                #if canImport(Darwin)
                XCTFail("Missing system encoding")
                #endif
                continue
            }
            XCTAssertEqual(try TextDecoder.decode(bytes, preferred: charset).text, text)
        }
        let long = String(repeating: "a", count: 65535) + "中" + "尾"
        XCTAssertEqual(try TextDecoder.decode(Data(long.utf8)).text, long)
        XCTAssertEqual(try TextDecoder.decode(Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!).text, text)
        XCTAssertEqual(try TextDecoder.decode(Data([0xFE, 0xFF]) + text.data(using: .utf16BigEndian)!).text, text)
        XCTAssertEqual(try TextDecoder.decode(text.data(using: .utf16LittleEndian)!).text, text)
    }
    func testNoBOMUTF16BothByteOrders() throws {
        for text in ["第一章 中文測試\n正文。", "ASCII text\nline two", "第一章 😀\n正文。 EOF"] {
            for charset in [TextCharset.utf16LE, .utf16BE] {
                let bytes = try XCTUnwrap(text.data(using: try XCTUnwrap(charset.encoding)))
                let decoded = try TextDecoder.decode(bytes)
                XCTAssertEqual(decoded.text, text)
                XCTAssertEqual(decoded.charset, charset)
            }
        }
    }
    func testSparseNULUTF8IsNotUTF16() throws {
        for text in ["hello\0world!", "\0hello world", "A\0B!CDEF", "中文\0正文"] {
            let decoded = try TextDecoder.decode(Data(text.utf8))
            XCTAssertEqual(decoded.charset, .utf8)
            XCTAssertEqual(decoded.text, text)
        }
    }
    func testLegacySystemEncodings() throws {
        for charset in [TextCharset.gb18030, .gbk, .big5] {
            guard let encoding = charset.encoding, let bytes = "中文測試".data(using: encoding) else {
                #if canImport(Darwin)
                XCTFail("Darwin baseline must support legacy Chinese encodings")
                continue
                #else
                throw XCTSkip("Host Foundation does not provide legacy Chinese encodings")
                #endif
            }
            XCTAssertEqual(try TextDecoder.decode(bytes, preferred: charset).text, "中文測試")
        }
    }
    func testTextNavigationUnicodeBoundariesAndBinarySearch() throws {
        for text in ["😀x", "e\u{301}x", "👩‍👩‍👧‍👦x"] {
            let ns = text as NSString
            let expected = ns.rangeOfComposedCharacterSequence(at: 0).length
            XCTAssertEqual(try TextNavigation.pageLength(in: ns, offset: 0, available: ns.length, visible: 0), expected)
            XCTAssertThrowsError(try TextNavigation.pageLength(in: ns, offset: 0, available: ns.length, visible: 1))
        }
        let starts = Array(stride(from: 0, to: 50_000, by: 10))
        for offset in [-1, 0, 9, 10, 10_001, Int.max] {
            XCTAssertEqual(TextNavigation.page(for: offset, starts: starts), starts.lastIndex(where: { $0 <= offset }) ?? 0)
        }
        XCTAssertEqual(try TextNavigation.formFeeds(in: "😀\u{000C}body\u{000C}" as NSString), [2, 7])
        XCTAssertEqual(try TextNavigation.formFeeds(in: String(repeating: "body", count: 100_000) as NSString), [])
    }
    func testTextParsingCancellationAndLargeLines() throws {
        XCTAssertThrowsError(try ChapterParser.parse("第一章 标题\n正文", isCancelled: { true })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertThrowsError(try TextNavigation.formFeeds(in: "text" as NSString, isCancelled: { true }))
        let text = String(repeating: "😀", count: 100_000) + "\n第一章 标题\n正文\u{000C}第二章 标题\n正文"
        let parsed = try ChapterParser.parse(text)
        XCTAssertEqual(parsed.text, text)
        XCTAssertEqual(parsed.chapters.map(\.offset), [200_001, 200_011])
        let spaced = String(repeating: " ", count: 2048) + "第一章 标题\n" + String(repeating: " ", count: 2048) + "正文"
        XCTAssertEqual(try ChapterParser.parse(spaced).chapters.map(\.title), ["第一章 标题"])
        let markdown = "## " + String(repeating: "长标题", count: 1000)
        XCTAssertEqual(try ChapterParser.parse(markdown).chapters.first?.title, String(markdown.dropFirst(3)))
    }
    func testComicSafety() {
        let xml = "<ComicInfo><Series>系列</Series><Title>标题</Title><Nested><Title>忽略</Title></Nested></ComicInfo>"
        XCTAssertEqual(ComicInfoParser.parse(Data(xml.utf8))?.title, "标题")
        XCTAssertNil(ComicInfoParser.parse(Data("<!DOCTYPE ComicInfo [<!ENTITY ext SYSTEM 'file:///private/test'>]><ComicInfo/>".utf8)))
        XCTAssertNil(ComicInfoParser.parse("<!DOCTYPE ComicInfo><ComicInfo/>".data(using: .utf16LittleEndian)!))
        XCTAssertNil(ComicInfoParser.parse(Data(repeating: 32, count: 524289)))
        let exact = "<ComicInfo>" + String(repeating: " ", count: 524288 - 23) + "</ComicInfo>"
        XCTAssertEqual(exact.utf8.count, 524288)
        XCTAssertNotNil(ComicInfoParser.parse(Data(exact.utf8)))
        XCTAssertNil(ComicInfoParser.parse(Data(("<ComicInfo>" + String(repeating: "<a>", count: 32) + String(repeating: "</a>", count: 32) + "</ComicInfo>").utf8)))
        let field = "<ComicInfo><Title>" + String(repeating: "a", count: 600) + "</Title></ComicInfo>"
        XCTAssertEqual(ComicInfoParser.parse(Data(field.utf8))?.title?.utf16.count, 512)
    }
}
