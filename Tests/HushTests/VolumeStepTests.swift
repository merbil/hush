import XCTest
@testable import Hush

final class VolumeStepTests: XCTestCase {
    func testMovesInMacOSSteps() {
        XCTAssertEqual(AudioOutput.step(from: 0.5, up: true, fine: false), 9 / 16)
        XCTAssertEqual(AudioOutput.step(from: 0.5, up: false, fine: false), 7 / 16)
        XCTAssertEqual(AudioOutput.step(from: 0.5, up: true, fine: true), 33 / 64)
    }

    func testStaysInRange() {
        XCTAssertEqual(AudioOutput.step(from: 1, up: true, fine: false), 1)
        XCTAssertEqual(AudioOutput.step(from: 0, up: false, fine: false), 0)
    }

    /// A press must always move the level, even when it sits between two steps.
    func testNeverGetsStuckBetweenSteps() {
        for percent in 1...99 {
            let level = Float(percent) / 100
            XCTAssertGreaterThan(AudioOutput.step(from: level, up: true, fine: false), level)
            XCTAssertLessThan(AudioOutput.step(from: level, up: false, fine: false), level)
        }
    }
}
