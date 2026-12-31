import AppKit
import XCTest
@testable import AppUpdater

@MainActor
final class ApplicationTerminationTests: XCTestCase {
    func testQuitAllowsAnAsynchronousReplyOutsideNestedLoops() async {
        _ = ReplyApplication.shared
        var terminations = 0
        var replied = false
        let done = expectation(description: "quit callback")
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                ApplicationTermination.schedule {
                    terminations += 1
                    DispatchQueue.main.async { replied = true }
                    self.runLoop(.modalPanel, for: 1) { replied }
                    XCTAssertTrue(replied, "The main queue must be able to send the termination reply")
                    done.fulfill()
                }
                DispatchQueue.main.async {
                    self.runLoop(.modalPanel, for: 0.1) { terminations != 0 }
                    XCTAssertEqual(terminations, 0)
                    continuation.resume()
                }
                self.runLoop(.default, for: 0.1) { terminations != 0 }
                XCTAssertEqual(terminations, 0)
            }
        }
        await fulfillment(of: [done], timeout: 3)
        XCTAssertEqual(terminations, 1)
    }

    private func runLoop(_ mode: RunLoop.Mode, for duration: TimeInterval, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(duration)
        while !done(), Date() < deadline {
            CFRunLoopRunInMode(CFRunLoopMode(mode.rawValue as CFString), 0, true)
            usleep(1000)
        }
    }
}
