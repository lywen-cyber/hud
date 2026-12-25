import XCTest
@testable import HUDLite

/// ScrubCapsule's drag math: 14pt per step, speed gain up to 4x,
/// truncates toward zero, clamps to the range.
final class ScrubMathTests: XCTestCase {
    func testOneStepPer14Points() {
        XCTAssertEqual(ScrubMath.steps(for: 14), 1)
        XCTAssertEqual(ScrubMath.steps(for: -14), -1)
    }

    func testShortWiggleIsNoStep() {
        XCTAssertEqual(ScrubMath.steps(for: 13), 0)
        XCTAssertEqual(ScrubMath.steps(for: -13), 0)
        XCTAssertEqual(ScrubMath.steps(for: 0), 0)
    }

    func testGainGrowsWithTravelUpTo4x() {
        XCTAssertEqual(ScrubMath.gain(for: 0), 1, accuracy: 0.001)
        XCTAssertEqual(ScrubMath.gain(for: 100), 1, accuracy: 0.001)
        XCTAssertEqual(ScrubMath.gain(for: 250), 2, accuracy: 0.001)
        XCTAssertEqual(ScrubMath.gain(for: 550), 4, accuracy: 0.001)
        XCTAssertEqual(ScrubMath.gain(for: 1000), 4, accuracy: 0.001)
    }

    func testLongDragYieldsManySteps() {
        // 600pt at 4x gain = 2400 scaled points / 14 = 171 steps.
        XCTAssertEqual(ScrubMath.steps(for: 600), 171)
    }

    func testClamped() {
        XCTAssertEqual(ScrubMath.clamped(3, in: 1...5), 3)
        XCTAssertEqual(ScrubMath.clamped(0, in: 1...5), 1)
        XCTAssertEqual(ScrubMath.clamped(9, in: 1...5), 5)
    }
}
