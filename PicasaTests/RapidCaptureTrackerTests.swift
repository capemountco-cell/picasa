import XCTest
@testable import Picasa

final class RapidCaptureTrackerTests: XCTestCase {
    private let printA = FrameFingerprint(values: Array(repeating: 0.3, count: 256))
    private let printB = FrameFingerprint(values: Array(repeating: 0.6, count: 256))
    private let quad = Quad.inset

    /// Feeds frames at 10 fps; returns the times at which a capture fired.
    private func run(_ tracker: RapidCaptureTracker, frames: [(Quad?, FrameFingerprint?)], start: TimeInterval = 0) -> [TimeInterval] {
        var fired: [TimeInterval] = []
        for (i, f) in frames.enumerated() {
            let t = start + Double(i) * 0.1
            if tracker.update(quad: f.0, fingerprint: f.1, at: t) { fired.append(t) }
        }
        return fired
    }

    func testFiresOnceAfterPrintHoldsStill() {
        let tracker = RapidCaptureTracker()
        let fired = run(tracker, frames: Array(repeating: (quad, printA), count: 20))
        XCTAssertEqual(fired.count, 1, "a print that stays put is captured exactly once")
        XCTAssertGreaterThanOrEqual(fired[0], tracker.settings.stableDuration)
        XCTAssertEqual(tracker.phase, .waitingForNext)
    }

    func testDoesNotFireBeforeStableDuration() {
        let tracker = RapidCaptureTracker()
        let fired = run(tracker, frames: Array(repeating: (quad, printA), count: 4)) // 0.0–0.3 s
        XCTAssertTrue(fired.isEmpty)
        XCTAssertGreaterThan(tracker.settleProgress(at: 0.3), 0)
    }

    func testNoPrintNeverFires() {
        let tracker = RapidCaptureTracker()
        XCTAssertTrue(run(tracker, frames: Array(repeating: (nil, printA), count: 30)).isEmpty)
    }

    func testTinyRectanglesAreIgnored() {
        let tiny = Quad(topLeft: CGPoint(x: 0.4, y: 0.4), topRight: CGPoint(x: 0.5, y: 0.4),
                        bottomRight: CGPoint(x: 0.5, y: 0.5), bottomLeft: CGPoint(x: 0.4, y: 0.5))
        let tracker = RapidCaptureTracker()
        XCTAssertTrue(run(tracker, frames: Array(repeating: (tiny, printA), count: 30)).isEmpty)
    }

    func testMovingPrintRestartsSettling() {
        let tracker = RapidCaptureTracker()
        var frames: [(Quad?, FrameFingerprint?)] = []
        for i in 0..<10 {
            var q = quad
            q.topLeft.x += CGFloat(i) * 0.05 // keeps sliding
            frames.append((q, printA))
        }
        XCTAssertTrue(run(tracker, frames: frames).isEmpty, "never still, never captured")
    }

    func testRemovingPrintAllowsNextCapture() {
        let tracker = RapidCaptureTracker()
        var frames: [(Quad?, FrameFingerprint?)] = Array(repeating: (quad, printA), count: 10)
        frames += Array(repeating: (nil, printB), count: 5) // hand / print removed
        frames += Array(repeating: (quad, printB), count: 10) // next print in the same spot
        let fired = run(tracker, frames: frames)
        XCTAssertEqual(fired.count, 2)
    }

    func testNewPrintOnTopOfStackIsDetectedByContent() {
        let tracker = RapidCaptureTracker()
        var frames: [(Quad?, FrameFingerprint?)] = Array(repeating: (quad, printA), count: 10)
        // The rectangle never disappears, but the picture changes.
        frames += Array(repeating: (quad, printB), count: 10)
        XCTAssertEqual(run(tracker, frames: frames).count, 2)
    }

    func testBriefDropoutDoesNotCountAsNewPrint() {
        let tracker = RapidCaptureTracker()
        var frames: [(Quad?, FrameFingerprint?)] = Array(repeating: (quad, printA), count: 10)
        frames.append((nil, printA)) // one missed detection
        frames += Array(repeating: (quad, printA), count: 10)
        XCTAssertEqual(run(tracker, frames: frames).count, 1)
    }

    func testResetStartsOver() {
        let tracker = RapidCaptureTracker()
        _ = run(tracker, frames: Array(repeating: (quad, printA), count: 10))
        tracker.reset()
        XCTAssertEqual(tracker.phase, .searching)
        XCTAssertEqual(run(tracker, frames: Array(repeating: (quad, printA), count: 10), start: 5).count, 1)
    }

    func testFingerprintDistance() {
        XCTAssertEqual(printA.distance(to: printA), 0)
        XCTAssertEqual(printA.distance(to: printB), 0.3, accuracy: 1e-6)
        XCTAssertEqual(printA.distance(to: FrameFingerprint(values: [1])), 1)
    }
}
