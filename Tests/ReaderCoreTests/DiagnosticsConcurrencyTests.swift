import XCTest
import Dispatch
@testable import ReaderCore

final class DiagnosticsConcurrencyTests: XCTestCase {
    func testTimeoutAndCompletionRaceResumesExactlyOnce() async {
        for _ in 0..<50 {
            let status: ProbeStatus = await withCheckedContinuation { continuation in
                let latch = ProbeLatch(continuation)
                DispatchQueue.concurrentPerform(iterations: 16) { index in latch.finish(index.isMultiple(of: 2) ? .pass : .timeout) }
            }
            XCTAssertTrue(status == .pass || status == .timeout)
        }
    }
    func testRepeatedCompletionPreservesFirstResult() async {
        let status: ProbeStatus = await withCheckedContinuation { continuation in let latch = ProbeLatch(continuation); latch.finish(.pass); latch.finish(.fail); latch.finish(.timeout) }
        XCTAssertEqual(status, .pass)
    }
}
