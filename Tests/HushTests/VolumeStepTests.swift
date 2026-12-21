import XCTest
@testable import Hush

final class VolumeStepTests: XCTestCase {
    private let suite = "hush-volume-step-tests"
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testDefaultsAndSavedSteps() {
        XCTAssertEqual(VolumeStep.output.percent(in: defaults), 6)
        XCTAssertEqual(VolumeStep.monitor.percent(in: defaults), 1)
        defaults.set(3, forKey: VolumeStep.output.rawValue)
        XCTAssertEqual(VolumeStep.output.percent(in: defaults), 3)
        XCTAssertEqual(VolumeStep.monitor.percent(in: defaults), 1)
    }

    /// A zero step would make the keys do nothing; a huge one could blast the speakers.
    func testOddSavedValuesStayInRange() {
        defaults.set(0, forKey: VolumeStep.monitor.rawValue)
        XCTAssertEqual(VolumeStep.monitor.percent(in: defaults), 1)
        defaults.set(100, forKey: VolumeStep.monitor.rawValue)
        XCTAssertEqual(VolumeStep.monitor.percent(in: defaults), 10)
    }

    /// AirPods snap to 16 levels: 1% steps must still get from silent to full, and back.
    func testSmallStepsMoveACoarseOutput() {
        var memory = VolumeMemory()
        var reported: Float = 0
        for direction in [1, -1] {
            for _ in 0..<100 {
                let next = memory.level(of: 7, reported: reported) + direction
                reported = (Float(next) / 100 * 16).rounded() / 16
                memory.remember(next, of: 7, reported: reported)
            }
            XCTAssertEqual(reported, direction == 1 ? 1 : 0)
        }
    }

    func testForgetsWhenSomethingElseChangesTheVolume() {
        var memory = VolumeMemory()
        memory.remember(31, of: 7, reported: 0.3125)
        XCTAssertEqual(memory.level(of: 7, reported: 0.3125), 31)
        XCTAssertEqual(memory.level(of: 7, reported: 0.8), 80)
        XCTAssertEqual(memory.level(of: 8, reported: 0.5), 50)
    }
}
