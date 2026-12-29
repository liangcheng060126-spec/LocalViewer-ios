import Foundation
import XCTest
@testable import ReaderCore

final class RuntimeDiagnosticsTests: XCTestCase {
    func testHostClassificationNeverReturnsTheHost() {
        let cases: [(String?, DiagnosticHostClass)] = [
            (nil, .none), ("", .none), ("192.168.5.24", .ipv4Lan), ("192.16895.24", .malformedHost),
            ("127.0.0.1", .ipv4Loopback), ("127.255.1.2", .ipv4Loopback), ("example.com", .hostname),
            ("10.1.2.3", .ipv4Lan), ("172.16.0.1", .ipv4Lan), ("172.31.255.1", .ipv4Lan),
            ("169.254.1.1", .ipv4Lan), ("172.32.0.1", .ipv4Public), ("8.8.8.8", .ipv4Public),
            ("256.1.2.3", .malformedHost), ("192.168.1", .malformedHost), ("192..1.2", .malformedHost),
            ("192.168.01.2", .malformedHost), ("2130706433", .malformedHost), ("bad host", .malformedHost),
            ("-bad.example", .malformedHost), ("bad..example", .malformedHost), ("example.com.", .hostname),
            ("::1", .ipv6), ("[::1]", .ipv6), ("fe80::1%en0", .ipv6), ("bad:host", .malformedHost)
        ]
        for (host, expected) in cases { XCTAssertEqual(DiagnosticHostClass.classify(host), expected) }
    }

    func testEndpointOnlyRetainsCategories() throws {
        let url = try XCTUnwrap(URL(string: "http://synthetic-user:synthetic-secret@192.168.5.24:5244/private-file.txt?token=synthetic-token"))
        let endpoint = DiagnosticEndpoint.classify(url)
        XCTAssertEqual(endpoint.hostClass, .ipv4Lan); XCTAssertEqual(endpoint.schemeClass, .http); XCTAssertEqual(endpoint.portClass, .custom)
        XCTAssertEqual(DiagnosticEndpoint.classify(URL(string: "https://example.com")).portClass, .standard)
        XCTAssertEqual(DiagnosticEndpoint.classify(URL(string: "smb://example.com:445")).portClass, .standard)
        XCTAssertEqual(DiagnosticEndpoint.classify(URL(string: "file:///private/test.txt")).hostClass, .none)
        XCTAssertEqual(DiagnosticEndpoint.classify(URL(string: "file:///private/test.txt")).portClass, .none)
        XCTAssertEqual(DiagnosticEndpoint.classify(nil).schemeClass, .none)
        XCTAssertEqual(DiagnosticEndpoint.classify(URL(string: "custom://example.com:345")).schemeClass, .other)
    }

    func testRingBufferKeepsLatest80InOrder() {
        let log = RuntimeDiagnostics()
        for _ in 0..<123 { log.record(subsystem: .network, protocolKind: .webdav, action: .list, phase: .parse, outcome: .ok) }
        let report = log.snapshot()
        XCTAssertEqual(report.eventCount, 80)
        XCTAssertEqual(report.events.map(\.seq), Array(44...123))
        XCTAssertEqual(report.events.map(\.elapsedMs), report.events.map(\.elapsedMs).sorted())
        XCTAssertTrue(report.events.allSatisfy { (0...Int(Int32.max)).contains($0.elapsedMs) })
    }

    func testClearPreservesSequenceAndSnapshotValueSemantics() {
        let log = RuntimeDiagnostics()
        log.record(subsystem: .library, action: .importFiles, phase: .complete, outcome: .ok)
        let before = log.snapshot()
        log.clear(); XCTAssertEqual(log.snapshot().eventCount, 0)
        log.record(subsystem: .privacy, action: .lock, phase: .complete, outcome: .ok)
        XCTAssertEqual(log.snapshot().events.first?.seq, 2)
        XCTAssertEqual(before.events.first?.seq, 1); XCTAssertEqual(before.eventCount, 1)
    }

    func testConcurrentWritesAndSnapshotsAreAtomic() {
        let log = RuntimeDiagnostics()
        DispatchQueue.concurrentPerform(iterations: 2000) { _ in
            log.record(subsystem: .smb, protocolKind: .smb, action: .list, phase: .response, outcome: .ok)
            let snapshot = log.snapshot()
            XCTAssertLessThanOrEqual(snapshot.eventCount, 80)
            XCTAssertEqual(Set(snapshot.events.map(\.seq)).count, snapshot.eventCount)
            XCTAssertEqual(snapshot.events.map(\.seq), snapshot.events.map(\.seq).sorted())
        }
        XCTAssertEqual(log.snapshot().events.map(\.seq), Array(1921...2000))
    }

    func testConcurrentClearAndWritesNeverExceedCapacity() {
        let log = RuntimeDiagnostics()
        DispatchQueue.concurrentPerform(iterations: 400) { index in
            if index % 11 == 0 { log.clear() }
            else { log.record(subsystem: .backup, action: .backupRestore, phase: .commit, outcome: .ok) }
            let snapshot = log.snapshot()
            XCTAssertLessThanOrEqual(snapshot.eventCount, 80)
            XCTAssertEqual(snapshot.events.map(\.seq), snapshot.events.map(\.seq).sorted())
        }
    }

    func testHTTPAndOSIntegersAreValidatedAtStorageBoundary() {
        let log = RuntimeDiagnostics()
        for code in [Int.min, -1, 0, 99, 100, 207, 599, 600, Int.max] {
            log.record(subsystem: .network, action: .read, phase: .response, outcome: .fail, httpStatus: code, osErrorCode: code)
        }
        XCTAssertEqual(log.snapshot().events.compactMap(\.httpStatus), [100, 207, 599])
        XCTAssertEqual(log.snapshot().events.compactMap(\.osErrorCode), [-1])
        for code in [-1003, -1004, -1001, -1022, -1200, -1206, 61, 110, -25308] {
            XCTAssertEqual(DiagnosticError.allowedOSCode(code), code)
        }
        XCTAssertNil(DiagnosticError.allowedOSCode(123456789)); XCTAssertNil(DiagnosticError.allowedOSCode(nil))
    }

    func testURLErrorClassificationKeepsNumericCauseBeforeMapping() {
        let cases: [(Int, DiagnosticFailureCode, DiagnosticDetailCode, DiagnosticPhase)] = [
            (-1003, .offline, .dnsNotFound, .connect), (-1004, .offline, .connectionRefused, .connect),
            (-1001, .timeout, .timedOut, .connect), (-1022, .insecureTransport, .atsBlocked, .validate),
            (-1200, .tls, .tlsFailed, .tls), (-1206, .tls, .tlsFailed, .tls), (-999, .cancelled, .none, .complete)
        ]
        for (code, failure, detail, phase) in cases {
            let value = DiagnosticError.classify(NSError(domain: NSURLErrorDomain, code: code, userInfo: [NSLocalizedDescriptionKey: "sensitive synthetic error"]))
            XCTAssertEqual(value.osErrorCode, code); XCTAssertEqual(value.failureCode, failure)
            XCTAssertEqual(value.detailCode, detail); XCTAssertEqual(value.phase, phase)
            XCTAssertEqual(value.outcome, code == -999 ? .cancelled : .fail)
        }
    }

    func testPOSIXAndUnknownDomainsDoNotLeakMessagesOrUnlistedCodes() {
        let posix = DiagnosticError.classify(NSError(domain: NSPOSIXErrorDomain, code: 13, userInfo: [NSLocalizedDescriptionKey: "private path"]))
        XCTAssertEqual(posix.osErrorCode, 13); XCTAssertEqual(posix.failureCode, .permission)
        let collision = DiagnosticError.classify(NSError(domain: "synthetic-sensitive-domain", code: -1003, userInfo: [:]))
        XCTAssertNil(collision.osErrorCode); XCTAssertEqual(collision.failureCode, .unknown)
        XCTAssertNil(DiagnosticError.classify(NSError(domain: NSOSStatusErrorDomain, code: Int.max)).osErrorCode)
        XCTAssertEqual(DiagnosticError.classify(CancellationError()).outcome, .cancelled)
    }

    func testKnownFailureEnumsAreExhaustivelyMapped() {
        for error in NetworkFailure.allCases { XCTAssertEqual(DiagnosticFailureCode(error).rawValue, error.rawValue) }
        for error: PlaybackFailure in [.network, .timeout, .http, .missing, .permission, .authentication, .range, .codec, .cancelled] {
            XCTAssertEqual(DiagnosticError.classify(error).failureCode.rawValue, error.rawValue)
        }
        let document: [DocumentError] = [.unsupported, .corrupt, .encrypted, .empty, .tooLarge, .invalidPath, .unavailable, .conflict]
        for error in document { XCTAssertNotEqual(DiagnosticError.classify(error).failureCode, .unknown) }
        let backup: [BackupFailure] = [.invalid, .tooLarge, .password, .authentication, .unsupported, .conflict, .rollback]
        for error in backup { XCTAssertNotEqual(DiagnosticError.classify(error).failureCode, .unknown) }
        XCTAssertEqual(DiagnosticError.classify(MediaServerHttpError(status: 401)).httpStatus, 401)
        XCTAssertNil(DiagnosticError.classify(MediaServerHttpError(status: 99999)).httpStatus)
    }

    func testListingBucketsRevealNoExactCount() {
        XCTAssertEqual(DiagnosticDetailCode.listing(-5), .emptyListing); XCTAssertEqual(DiagnosticDetailCode.listing(0), .emptyListing)
        XCTAssertEqual(DiagnosticDetailCode.listing(1), .listingSmall); XCTAssertEqual(DiagnosticDetailCode.listing(10), .listingSmall)
        XCTAssertEqual(DiagnosticDetailCode.listing(11), .listingMedium); XCTAssertEqual(DiagnosticDetailCode.listing(100), .listingMedium)
        XCTAssertEqual(DiagnosticDetailCode.listing(101), .listingLarge); XCTAssertEqual(DiagnosticDetailCode.listing(Int.max), .listingLarge)
    }

    func testJSONHasExactWhitelistAndNoSensitiveInput() throws {
        let log = RuntimeDiagnostics()
        let url = try XCTUnwrap(URL(string: "https://synthetic-user:synthetic-secret@example.com:5244/private-file.txt?token=synthetic-token#private-fragment"))
        let error = NSError(domain: NSURLErrorDomain, code: -1003, userInfo: [
            NSLocalizedDescriptionKey: "raw-sensitive-error 192.168.5.24 example.com private-file.txt",
            NSURLErrorFailingURLErrorKey: url, "username": "synthetic-user", "password": "synthetic-secret"
        ])
        let failure = DiagnosticError.classify(error)
        log.record(subsystem: .network, protocolKind: .webdav, action: .testConnection, phase: failure.phase,
                   outcome: failure.outcome, failureCode: failure.failureCode, httpStatus: 207, osErrorCode: failure.osErrorCode,
                   endpoint: .classify(url), detailCode: failure.detailCode)
        let json = try log.snapshot().json()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["app_version", "build", "event_count", "events"])
        let event = try XCTUnwrap((object["events"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(event.keys), ["seq", "elapsedMs", "subsystem", "protocolKind", "action", "phase", "outcome", "failureCode", "httpStatus", "osErrorCode", "hostClass", "schemeClass", "portClass", "detailCode"])
        XCTAssertEqual(object["app_version"] as? String, "1.1.4"); XCTAssertEqual(object["build"] as? Int, 11)
        let markdown = try log.snapshot().markdown()
        for secret in ["example.com", "192.168.5.24", "https://", "synthetic-user", "synthetic-secret", "private-file.txt", "synthetic-token", "private-fragment", "raw-sensitive-error", "username", "password", "userInfo", "NSURLErrorDomain"] {
            XCTAssertFalse(json.contains(secret)); XCTAssertFalse(markdown.contains(secret))
        }
        XCTAssertTrue(markdown.contains("| # | +ms |")); XCTAssertTrue(markdown.contains(json))
    }

    func testOfflineReportRemainsNineFieldsWhenCombined() throws {
        let offline = DiagnosticReport(channel: .local, device: .iphone, systemMajor: 18, systemMinor: 0, physical: false, statuses: [:])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try offline.json().utf8)) as? [String: Any])
        XCTAssertEqual(object.count, 9)
        let text = try RuntimeDiagnostics().snapshot().markdown(offline: offline)
        XCTAssertTrue(text.contains(try offline.json())); XCTAssertTrue(text.contains("\"event_count\" : 0"))
    }
}
