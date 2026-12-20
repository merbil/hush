import XCTest
@testable import HushCore

/// Made-up displays that behave like macOS: a display that is off leaves the online list.
final class FakeSystem: DisplaySystem {
    var displays: [SystemDisplay] = []
    /// Displays whose cable is out.
    var unplugged: Set<CGDirectDisplayID> = []
    var refusesToWake: Set<CGDirectDisplayID> = []
    var refusesToSleep: Set<CGDirectDisplayID> = []

    func add(_ id: CGDirectDisplayID, at x: CGFloat, virtual: Bool = false) {
        displays.append(SystemDisplay(id: id, key: "1-\(id)-9", name: "D\(id)", bounds: CGRect(x: x, y: 0, width: 100, height: 50),
                                      rotation: 0, isOn: true, isPrimary: false, isVirtual: virtual))
    }

    func online() -> [SystemDisplay] {
        displays.filter { $0.isOn && !unplugged.contains($0.id) }.map {
            var display = $0
            display.isPrimary = $0.bounds.origin == .zero
            return display
        }
    }

    func setEnabled(_ id: CGDirectDisplayID, _ enabled: Bool) throws {
        if enabled ? refusesToWake.contains(id) : refusesToSleep.contains(id) { throw HushError.coreGraphics("test", .failure) }
        if enabled && unplugged.contains(id) { return }
        displays[displays.firstIndex { $0.id == id }!].isOn = enabled
    }

    func setOrigins(_ origins: [CGDirectDisplayID: CGPoint]) throws {
        for (id, origin) in origins { displays[displays.firstIndex { $0.id == id }!].bounds.origin = origin }
    }

    func setRotation(_ degrees: Int, of id: CGDirectDisplayID) -> Bool { true }
    func pause(_ seconds: Double) async {}
    func x(_ id: CGDirectDisplayID) -> CGFloat { displays.first { $0.id == id }!.bounds.minX }
    func isOn(_ id: CGDirectDisplayID) -> Bool { displays.first { $0.id == id }!.isOn }
}

@MainActor
final class RecoveryTests: XCTestCase {
    private let suite = "hush.tests"
    private var defaults: UserDefaults!
    private var system: FakeSystem!
    private var hush: DisplayController!
    private let main = "1-1-9", side = "1-2-9"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        system = FakeSystem()
        system.add(1, at: 0)
        system.add(2, at: -100)
        hush = DisplayController(defaults: defaults, system: system)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testOffAndOnRestoresLayout() async throws {
        try hush.turnOff(main)
        XCTAssertFalse(system.isOn(1))
        XCTAssertEqual(system.x(2), 0, "the other screen becomes primary")
        try await hush.turnOn(main)
        XCTAssertTrue(system.isOn(1))
        XCTAssertEqual(system.x(1), 0)
        XCTAssertEqual(system.x(2), -100)
    }

    func testFailedWakeStaysListedAndCanBeRetried() async throws {
        try hush.turnOff(main)
        system.refusesToWake = [1]
        do { try await hush.turnAllOn(); XCTFail("should fail") } catch {}
        XCTAssertEqual(hush.display(main)?.isActive, false, "still in the menu")
        system.refusesToWake = []
        try await hush.turnAllOn()
        XCTAssertTrue(system.isOn(1))
        XCTAssertEqual(system.x(2), -100, "layout restored after the retry")
    }

    func testFailedSingleWakeCanBeRetried() async throws {
        try hush.turnOff(main)
        system.refusesToWake = [1]
        do { try await hush.turnOn(main); XCTFail("should fail") } catch {}
        system.refusesToWake = []
        try await hush.turnOn(main)
        XCTAssertTrue(system.isOn(1))
    }

    func testLateArrivalIsNotTurnedOffAgain() async throws {
        try hush.turnOff(main)
        system.refusesToWake = [1]
        try? await hush.turnOn(main)
        system.displays[0].isOn = true // macOS brings it back later
        hush.finishLateWakes()
        try hush.reapplyDesiredState()
        XCTAssertTrue(system.isOn(1))
        XCTAssertTrue(hush.waking.isEmpty)
        XCTAssertEqual(system.x(2), -100)
    }

    func testOneFailureDoesNotStopTheOthers() async throws {
        system.add(3, at: 100)
        try hush.turnOff(main)
        try hush.turnOff("1-3-9")
        system.refusesToWake = [1]
        try? await hush.turnAllOn()
        XCTAssertTrue(system.isOn(3))
    }

    func testVirtualDisplayDoesNotCountAsAScreen() {
        system.displays.removeAll { $0.id == 2 }
        system.add(7, at: 100, virtual: true)
        XCTAssertEqual(hush.displays().map(\.key), [main])
        XCTAssertThrowsError(try hush.turnOff(main))
        XCTAssertTrue(system.isOn(1))
    }

    func testUnpluggingTheLastScreenIsNoticed() async throws {
        try hush.turnOff(main)
        XCTAssertFalse(hush.isStranded)
        system.unplugged = [2]
        system.add(7, at: 0, virtual: true) // macOS's placeholder must not hide the problem
        XCTAssertTrue(hush.isStranded)
        try await hush.turnAllOn()
        XCTAssertTrue(system.isOn(1))
        XCTAssertFalse(hush.isStranded)
    }

    func testLogoutForgetsWhatWasOffButRelaunchDoesNot() throws {
        hush.beginSession("a")
        try hush.turnOff(main)
        hush.beginSession("a")
        XCTAssertEqual(hush.desiredOff, [main])
        system.displays[0].isOn = true // what a new login does
        hush.beginSession("b")
        try hush.reapplyDesiredState()
        XCTAssertTrue(system.isOn(1))
    }

    func testReapplyAfterSleepTurnsOffAgainUnlessItIsTheLastScreen() throws {
        try hush.turnOff(main)
        system.displays[0].isOn = true
        try hush.reapplyDesiredState()
        XCTAssertFalse(system.isOn(1))
        system.displays[0].isOn = true
        system.unplugged = [2]
        try hush.reapplyDesiredState()
        XCTAssertTrue(system.isOn(1))
        XCTAssertTrue(hush.desiredOff.isEmpty)
    }

    func testRefusedOffLeavesTheLayoutAlone() {
        system.refusesToSleep = [1]
        XCTAssertThrowsError(try hush.turnOff(main))
        XCTAssertEqual(system.x(1), 0)
        XCTAssertEqual(system.x(2), -100)
        XCTAssertTrue(hush.desiredOff.isEmpty)
    }
}
