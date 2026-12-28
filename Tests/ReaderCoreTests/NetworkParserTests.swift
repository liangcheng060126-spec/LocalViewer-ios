import XCTest
@testable import ReaderCore

final class NetworkParserTests: XCTestCase {
    private let base = URL(string: "https://nas.example/dav/")!
    private func dav(_ body: String, namespace: String = "d:") -> Data {
        Data(("<" + namespace + "multistatus xmlns:d=\"DAV:\" xmlns=\"DAV:\">" + body + "</" + namespace + "multistatus>").utf8)
    }
    private func response(_ href: String, properties: String, status: String = "200 OK") -> String {
        "<d:response><d:href>" + href + "</d:href><d:propstat><d:prop>" + properties + "</d:prop><d:status>HTTP/1.1 " + status + "</d:status></d:propstat></d:response>"
    }
    func testWebDAVNamespacedXMLAndEscapedName() throws {
        let data = dav(response("/dav/Books%20%26%20Art.cbz", properties: "<d:displayname>Books &amp; Art</d:displayname><d:getcontentlength>4294967300</d:getcontentlength><d:getetag>&quot;v1&quot;</d:getetag>"))
        let entry = try XCTUnwrap(WebDAVParser.parse(data, base: base).first)
        XCTAssertEqual(entry.path, "Books & Art.cbz"); XCTAssertEqual(entry.size, 4_294_967_300); XCTAssertEqual(entry.validator, "\"v1\"")
    }
    func testWebDAVDefaultNamespace() throws {
        let data = Data("<multistatus xmlns=\"DAV:\"><response><href>/dav/a.txt</href><propstat><prop><getcontentlength>9</getcontentlength></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>".utf8)
        XCTAssertEqual(try WebDAVParser.parse(data, base: base).first?.size, 9)
    }
    func testWebDAVSkipsSelfAndDepthTwo() throws {
        let data = dav(response("/dav/", properties: "<d:resourcetype><d:collection/></d:resourcetype>") + response("/dav/sub/a", properties: "<d:getcontentlength>2</d:getcontentlength>"))
        XCTAssertTrue(try WebDAVParser.parse(data, base: base).isEmpty)
    }
    func testWebDAVCollectionsAndPartialFailure() throws {
        let data = dav(response("/dav/books/", properties: "<d:resourcetype><d:collection/></d:resourcetype>") + response("/dav/denied", properties: "<d:getcontentlength>2</d:getcontentlength>", status: "403 Forbidden"))
        let entries = try WebDAVParser.parse(data, base: base); XCTAssertEqual(entries.count, 1); XCTAssertTrue(entries[0].isDirectory)
    }
    func testWebDAVPrivilegeDowngradesWrite() throws {
        let data = dav(response("/dav/a", properties: "<d:current-user-privilege-set><d:privilege><d:read/></d:privilege></d:current-user-privilege-set>"))
        XCTAssertEqual(try WebDAVParser.parse(data, base: base, capabilities: [.read, .upload, .delete])[0].capabilities, .localReadOnly)
    }
    func testWebDAVRejectsXXEAndMalformedXML() {
        for input in ["<!DOCTYPE x [<!ENTITY e SYSTEM 'file:///etc/passwd'>]><multistatus>&e;</multistatus>", "<multistatus><response>", "<html/>"] { XCTAssertThrowsError(try WebDAVParser.parse(Data(input.utf8), base: base)) }
    }
    func testWebDAVRejectsCrossOriginHref() { XCTAssertThrowsError(try WebDAVParser.parse(dav(response("https://attacker.example/a", properties: "<d:getcontentlength>2</d:getcontentlength>")), base: base)) }
    func testWebDAVRejectsEntityDeclarationInUTF16() { XCTAssertThrowsError(try WebDAVParser.parse("<!DOCTYPE x><multistatus/>".data(using: .utf16LittleEndian)!, base: base)) }
    func testWebDAVRejectsOversizedDocument() { XCTAssertThrowsError(try WebDAVParser.parse(Data(repeating: 32, count: SafeXML.maxBytes + 1), base: base)) }
    func testOPDSAtomNavigationPaginationCoverAndAcquisition() throws {
        let data = Data("<feed xmlns=\"http://www.w3.org/2005/Atom\"><link rel=\"next\" href=\"?page=2\"/><link rel=\"search\" href=\"search\"/><entry><id>book-1</id><title>Book</title><author><name>Writer</name></author><link rel=\"http://opds-spec.org/acquisition\" href=\"book.epub\"/><link rel=\"http://opds-spec.org/image/thumbnail\" href=\"cover.jpg\"/></entry><entry><title>Folder</title><link type=\"application/atom+xml\" href=\"folder\"/></entry></feed>".utf8)
        let page = try OPDSParser.parse(data, base: base)
        XCTAssertEqual(page.entries.count, 2); XCTAssertEqual(page.entries[0].kind, .epub); XCTAssertEqual(page.entries[0].author, "Writer")
        XCTAssertEqual(page.entries[0].cover?.lastPathComponent, "cover.jpg"); XCTAssertTrue(page.entries[1].isDirectory); XCTAssertNotNil(page.next); XCTAssertNotNil(page.search)
    }
    func testOPDS2JSONNavigationAndGroups() throws {
        let data = Data(#"{"navigation":[{"title":"Library","href":"catalog"}],"links":[{"rel":"next","href":"?page=2"}],"groups":[{"publications":[{"metadata":{"identifier":"one","title":"Title","author":[{"name":"A"}]},"links":[{"rel":"http://opds-spec.org/acquisition/open-access","href":"file.pdf"}],"images":[{"href":"cover.jpg"}]}]}]}"#.utf8)
        let page = try OPDSParser.parse(data, base: base)
        XCTAssertEqual(page.entries.count, 2); XCTAssertEqual(page.entries[1].id, "one"); XCTAssertEqual(page.entries[1].kind, .pdf); XCTAssertEqual(page.entries[1].author, "A"); XCTAssertNotNil(page.next)
    }
    func testOPDSReadOnlyAndNoScriptLinks() throws {
        XCTAssertNil(OPDSParser.link("javascript:alert(1)", base: base)); XCTAssertNil(OPDSParser.link("file:///etc/passwd", base: base))
        let data = Data(#"{"publications":[{"metadata":{"title":"Title"},"links":[{"rel":"http://opds-spec.org/acquisition","href":"book.epub"}]}]}"#.utf8)
        XCTAssertEqual(try OPDSParser.parse(data, base: base).entries[0].capabilities, .localReadOnly)
    }
    func testOPDSRejectsXXEAndBadJSON() {
        XCTAssertThrowsError(try OPDSParser.parse(Data("<!DOCTYPE feed><feed/>".utf8), base: base))
        XCTAssertThrowsError(try OPDSParser.parse(Data("{bad".utf8), base: base))
    }
    func testOPDSOpenSearchDescriptorAndQueryEscaping() throws {
        let data = Data("<OpenSearchDescription xmlns=\"http://a9.com/-/spec/opensearch/1.1/\"><Url type=\"application/atom+xml\" template=\"https://nas.example/search?q={searchTerms}&amp;page=1\"/></OpenSearchDescription>".utf8)
        let target = try OPDSParser.searchURL(OPDSParser.openSearch(data, base: base), term: "书 & token=other")
        let query = URLComponents(url: target, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query, [URLQueryItem(name: "q", value: "书 & token=other"), URLQueryItem(name: "page", value: "1")])
    }
    func testPlexJSONMachineIdentifierAndParts() throws {
        let data = Data(#"{"MediaContainer":{"machineIdentifier":"server-1","Metadata":[{"ratingKey":"42","key":"/library/metadata/42","type":"movie","title":"Film","thumb":"/thumb/42","Media":[{"Part":[{"key":"/parts/42/file.mkv","size":4294967300}]}]}]}}"#.utf8)
        let result = try ServerCatalogParser.plex(data); XCTAssertEqual(result.id, "server-1"); XCTAssertEqual(result.entries.first?.path, "/parts/42/file.mkv"); XCTAssertEqual(result.entries.first?.kind, .video)
    }
    func testPlexXMLIdentityAndLibrary() throws {
        let data = Data("<MediaContainer machineIdentifier=\"abc\"><Directory key=\"1\" title=\"Movies\"/></MediaContainer>".utf8)
        let result = try ServerCatalogParser.plex(data); XCTAssertEqual(result.id, "abc"); XCTAssertEqual(result.entries.count, 1); XCTAssertTrue(result.entries[0].isDirectory)
    }
    func testPlexMovieLibraryIsDirectory() throws {
        let entries = try ServerCatalogParser.plex(Data(#"{"MediaContainer":{"Directory":[{"key":"1","title":"Movies","type":"movie"}]}}"#.utf8)).entries
        XCTAssertTrue(try XCTUnwrap(entries.first).isDirectory)
    }
    func testOPDSMIMEAndSuggestedFilenameForExtensionlessAcquisition() throws {
        let data = Data(#"{"publications":[{"metadata":{"title":"Book"},"links":[{"rel":"http://opds-spec.org/acquisition","href":"/download/42","type":"application/epub+zip"}]}]}"#.utf8)
        let entry = try XCTUnwrap(OPDSParser.parse(data, base: base).entries.first)
        XCTAssertEqual(entry.kind, .epub); XCTAssertEqual(entry.suggestedFilename, "Book.epub")
    }
    func testWebDAVWriteContentDoesNotGrantDelete() throws {
        let data = dav(response("/dav/a.txt", properties: "<d:current-user-privilege-set><d:privilege><d:write-content/></d:privilege></d:current-user-privilege-set>"))
        let entry = try XCTUnwrap(WebDAVParser.parse(data, base: base, capabilities: [.read, .upload, .rename, .delete, .trash]).first)
        XCTAssertFalse(entry.capabilities.contains(.delete)); XCTAssertFalse(entry.capabilities.contains(.trash))
    }
    func testEmbyAndJellyfinViewsItemsAndMusic() throws {
        let data = Data(#"{"Items":[{"Id":"view","Name":"Movies","Type":"CollectionFolder"},{"Id":"ep","Name":"Episode","Type":"Episode"},{"Id":"song","Name":"Song","Type":"Audio"},{"Id":"album","Name":"Album","Type":"MusicAlbum"}]}"#.utf8)
        let entries = try ServerCatalogParser.fin(data); XCTAssertEqual(entries.map(\.kind), [.directory, .video, .audio, .directory]); XCTAssertTrue(entries.allSatisfy { $0.capabilities == .localReadOnly })
    }
    func testFinMalformedResponseRejected() { XCTAssertThrowsError(try ServerCatalogParser.fin(Data(#"{"Error":"invalid"}"#.utf8))) }
    func testSubsonicArtists() throws {
        let data = Data(#"{"subsonic-response":{"status":"ok","artists":{"index":[{"artist":[{"id":"artist-1","name":"Artist"}]}]}}}"#.utf8)
        let entries = try ServerCatalogParser.subsonic(data, category: "artists"); XCTAssertEqual(entries[0].path, "artist:artist-1"); XCTAssertTrue(entries[0].isDirectory)
    }
    func testSubsonicAlbumsSongsAndPlaylists() throws {
        let album = Data(#"{"subsonic-response":{"status":"ok","album":{"song":[{"id":"song-1","title":"Song","artist":"Artist","size":1234}]}}}"#.utf8)
        let entries = try ServerCatalogParser.subsonic(album, category: "album"); XCTAssertEqual(entries[0].kind, .audio); XCTAssertEqual(entries[0].author, "Artist")
        let playlist = Data(#"{"subsonic-response":{"status":"ok","playlists":{"playlist":[{"id":"p1","name":"Favorites"}]}}}"#.utf8)
        XCTAssertEqual(try ServerCatalogParser.subsonic(playlist, category: "playlists")[0].path, "playlist:p1")
    }
    func testSubsonicFailedAuthenticationRejected() { XCTAssertThrowsError(try ServerCatalogParser.subsonic(Data(#"{"subsonic-response":{"status":"failed","error":{"code":40}}}"#.utf8), category: "artists")) }
}
