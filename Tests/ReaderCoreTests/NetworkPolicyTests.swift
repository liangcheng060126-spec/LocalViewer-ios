import XCTest
@testable import ReaderCore

final class NetworkPolicyTests: XCTestCase {
    private let base = URL(string: "https://nas.example/dav/")!
    private func source() -> NetworkSource { var value = NetworkSource(); value.name = "NAS"; value.address = base.absoluteString; return value }
    func testImplicitHTTPDenied() {
        XCTAssertThrowsError(try NetworkPolicy.validate(URL(string: "http://192.168.1.2/dav")!, allowHTTP: false))
        XCTAssertThrowsError(try NetworkPolicy.validate(URL(string: "http://localhost")!, allowHTTP: false))
    }
    func testExplicitHTTPAcceptedByPolicy() throws { try NetworkPolicy.validate(URL(string: "http://192.168.1.2/dav")!, allowHTTP: true) }
    func testHTTPSAccepted() throws { try NetworkPolicy.validate(base, allowHTTP: false) }
    func testEmbeddedCredentialsRejected() {
        XCTAssertThrowsError(try NetworkPolicy.validate(URL(string: "https://user:secret@nas.example")!, allowHTTP: false))
    }
    func testNonHTTPAndMissingHostRejected() {
        for value in ["file:///etc/passwd", "ftp://nas.example", "https:/missing"] { XCTAssertThrowsError(try NetworkPolicy.validate(URL(string: value)!, allowHTTP: true)) }
    }
    func testEffectivePortsAndCase() {
        XCTAssertTrue(NetworkPolicy.sameOrigin(base, URL(string: "https://NAS.EXAMPLE:443/other")!))
        XCTAssertFalse(NetworkPolicy.sameOrigin(base, URL(string: "https://nas.example:8443/dav/")!))
    }
    func testAuthenticationPathScope() {
        XCTAssertTrue(NetworkPolicy.authenticationScope(URL(string: "https://nas.example/dav/file")!, base: base))
        XCTAssertFalse(NetworkPolicy.authenticationScope(URL(string: "https://nas.example/dav-other/file")!, base: base))
    }
    func testSameOriginRedirectKeepsAuthentication() throws {
        let result = try NetworkPolicy.redirect(from: base, to: base.appendingPathComponent("file"), headers: ["Authorization": "Basic sample"], allowHTTP: false, hops: 0)
        XCTAssertEqual(result.1["Authorization"], "Basic sample")
    }
    func testSameHostRedirectOutsideApprovedServiceStripsAuthentication() throws {
        let result = try NetworkPolicy.redirect(from: base, to: URL(string: "https://nas.example/other/file?token=secret")!, headers: ["Authorization": "sample"], allowHTTP: false, hops: 0, scope: base)
        XCTAssertTrue(result.1.isEmpty); XCTAssertNil(result.0.query)
    }
    func testCrossOriginStripsEverySensitiveHeader() throws {
        let headers = ["Authorization": "sample", "Cookie": "sample", "X-Plex-Token": "sample", "X-Emby-Token": "sample", "X-Unknown-Secret": "sample", "Range": "bytes=0-9", "Accept": "image/*"]
        let result = try NetworkPolicy.redirect(from: base, to: URL(string: "https://cdn.example/file")!, headers: headers, allowHTTP: false, hops: 0)
        XCTAssertEqual(result.1, ["Range": "bytes=0-9", "Accept": "image/*"])
    }
    func testCrossOriginStripsSubsonicAndTokenQuery() throws {
        let target = URL(string: "https://cdn.example/file?u=user&t=hash&s=salt&p=password&api_key=token&X-Plex-Token=secret&download=1")!
        let result = try NetworkPolicy.redirect(from: base, to: target, headers: [:], allowHTTP: false, hops: 0)
        XCTAssertEqual(URLComponents(url: result.0, resolvingAgainstBaseURL: false)?.queryItems, [URLQueryItem(name: "download", value: "1")])
    }
    func testHTTPSDowngradeRejectedEvenWhenHTTPApproved() {
        XCTAssertThrowsError(try NetworkPolicy.redirect(from: base, to: URL(string: "http://nas.example/dav")!, headers: [:], allowHTTP: true, hops: 0))
    }
    func testRedirectBound() {
        XCTAssertThrowsError(try NetworkPolicy.redirect(from: base, to: base, headers: [:], allowHTTP: false, hops: 8))
    }
    func testRelativeUnicodePathRoundtrip() throws {
        let url = try NetworkPolicy.child("书籍/第一章.cbz", base: base)
        XCTAssertEqual(try NetworkPolicy.relative(url.absoluteString, base: base), "书籍/第一章.cbz")
    }
    func testRemotePathEscapesRejected() {
        for value in ["https://other.example/dav/a", "/elsewhere/a", "/dav/%252e%252e/a", "/dav/a%2fb", "/dav/%2e%2e/a", "/dav/a%00"] {
            XCTAssertThrowsError(try NetworkPolicy.relative(value, base: base), value)
        }
    }
    func testChildTraversalRejected() {
        for value in ["../a", "a/../b", "/a", "a\\b", "a//b", "a:b"] { XCTAssertThrowsError(try NetworkPolicy.child(value, base: base)) }
    }
    func testSourceValidationRejectsSecretQuery() {
        var value = source(); value.address += "?token=secret"
        XCTAssertThrowsError(try value.validated())
    }
    func testSourceConcurrencyBounds() {
        var value = source(); value.concurrency = 0; XCTAssertThrowsError(try value.validated()); value.concurrency = 9; XCTAssertThrowsError(try value.validated())
    }
    func testSourceConfigurationHasNoCredentialFields() throws {
        let data = try JSONEncoder().encode(source()); let text = String(decoding: data, as: UTF8.self)
        for field in ["password", "username", "token", "Authorization"] { XCTAssertFalse(text.contains("\"" + field + "\"")) }
    }
    func testAlternateApprovalBindsAllGenerations() {
        var value = source(); value.serverID = "server-1"
        let approval = AlternateApproval(sourceID: value.id, primary: value.address, address: "https://backup.example", accountReference: value.accountReference, serverID: "server-1", revision: value.revision)
        XCTAssertTrue(approval.permits(value, observedID: "server-1"))
        XCTAssertFalse(approval.permits(value, observedID: "server-2"))
        var changed = value; changed.revision += 1; XCTAssertFalse(approval.permits(changed, observedID: "server-1"))
        changed = value; changed.accountReference = UUID(); XCTAssertFalse(approval.permits(changed, observedID: "server-1"))
        changed = value; changed.address = "https://new.example"; XCTAssertFalse(approval.permits(changed, observedID: "server-1"))
        changed = value; changed.id = UUID(); XCTAssertFalse(approval.permits(changed, observedID: "server-1"))
    }
    func testReadOnlyCatalogsCannotEscalateWrites() throws {
        for kind in [SourceKind.opds, .plex, .emby, .jellyfin, .navidrome] {
            var value = source(); value.kind = kind; value.allowWrites = true
            let caps = RemoteCapabilities.granted(source: value, serverWrites: true, trash: true)
            XCTAssertEqual(caps, .localReadOnly)
            for write in [SourceCapabilities.upload, .rename, .trash, .restore, .delete] {
                XCTAssertThrowsError(try value.require(write, granted: [.upload, .rename, .trash, .restore, .delete]))
            }
            try value.require(.read, granted: caps)
        }
    }
    func testFileSourceRequiresBothUserAndServerPermission() {
        var value = source(); XCTAssertEqual(RemoteCapabilities.granted(source: value, serverWrites: true), .localReadOnly)
        value.allowWrites = true; XCTAssertEqual(RemoteCapabilities.granted(source: value, serverWrites: false), .localReadOnly)
        XCTAssertTrue(RemoteCapabilities.granted(source: value, serverWrites: true).contains(.upload))
    }
    func testHTTPErrorMappingIsFixedAndRedacted() {
        XCTAssertEqual(NetworkFailure.http(401), .authentication); XCTAssertEqual(NetworkFailure.http(403), .permission)
        XCTAssertEqual(NetworkFailure.http(404), .notFound); XCTAssertEqual(NetworkFailure.http(412), .conflict); XCTAssertEqual(NetworkFailure.http(500), .server)
    }
    func testDigestChallengeQuotedCommaAndEscaping() throws {
        let value = try DigestChallenge.parse(#"Digest realm="private, files", nonce="abc\"def", qop="auth,auth-int", algorithm=SHA-256"#)
        XCTAssertEqual(value.realm, "private, files"); XCTAssertEqual(value.nonce, "abc\"def"); XCTAssertEqual(value.qop, ["auth", "auth-int"]); XCTAssertEqual(value.algorithm, "SHA-256")
    }
    func testDigestChallengeRejectsMalformedAndDuplicates() {
        for input in ["Basic realm=example", "Digest nonce=abc", "Digest realm=x, nonce=", "Digest realm=x, nonce=a, nonce=b", "Digest realm=\"unterminated, nonce=a"] { XCTAssertThrowsError(try DigestChallenge.parse(input)) }
    }
    func testDigestLegacyDefaults() throws { let value = try DigestChallenge.parse("Digest realm=files, nonce=abc"); XCTAssertEqual(value.algorithm, "MD5"); XCTAssertTrue(value.qop.isEmpty) }
}
