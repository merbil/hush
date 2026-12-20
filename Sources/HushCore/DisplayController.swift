import CoreGraphics
import Foundation

/// Turns displays off and on, moves the primary display out of the way first, and puts the
/// arrangement back afterwards. State lives in UserDefaults so the app and hushctl share it.
public final class DisplayController {
    private let defaults: UserDefaults
    private let system: DisplaySystem

    private enum Key {
        static let known = "knownDisplays"
        static let customNames = "customNames"
        static let saved = "savedArrangement"
        static let desiredOff = "desiredOff"
        static let waking = "wakingDisplays"
        static let fallback = "fallbackKey"
        static let lastSwitched = "lastSwitchedKey"
        static let rotationLocks = "rotationLocks"
        static let session = "loginSession"
    }

    public init(defaults: UserDefaults, system: DisplaySystem = MacDisplaySystem()) {
        self.defaults = defaults
        self.system = system
    }

    // MARK: - Listing

    /// Connected monitors plus the ones Hush turned off, primary first, then left to right.
    public func displays() -> [DisplayInfo] {
        let known = refresh()
        let off = notOn
        return known.filter { $0.isActive || off.contains($0.key) }.sorted {
            if $0.isPrimary != $1.isPrimary { return $0.isPrimary }
            return $0.bounds.minX < $1.bounds.minX
        }
    }

    public func display(_ key: String) -> DisplayInfo? {
        displays().first { $0.key == key }
    }

    public func name(of display: DisplayInfo) -> String {
        customNames[display.key] ?? display.systemName
    }

    public var customNames: [String: String] {
        get { defaults.dictionary(forKey: Key.customNames) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Key.customNames) }
    }

    /// The display that becomes primary when the primary one is turned off.
    public var fallbackKey: String? {
        get { defaults.string(forKey: Key.fallback) }
        set { defaults.set(newValue, forKey: Key.fallback) }
    }

    /// The display option-click toggles.
    public var lastSwitchedKey: String? {
        get { defaults.string(forKey: Key.lastSwitched) }
        set { defaults.set(newValue, forKey: Key.lastSwitched) }
    }

    /// Displays the user wants off.
    public private(set) var desiredOff: Set<String> {
        get { Set(defaults.stringArray(forKey: Key.desiredOff) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Key.desiredOff) }
    }

    /// Displays asked to come back that haven't yet. They stay listed, so waking can be tried
    /// again, and Hush never turns them back off by itself.
    public private(set) var waking: Set<String> {
        get { Set(defaults.stringArray(forKey: Key.waking) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Key.waking) }
    }

    private var notOn: Set<String> { desiredOff.union(waking) }

    public var savedArrangement: Arrangement? {
        guard let data = defaults.data(forKey: Key.saved) else { return nil }
        return try? JSONDecoder().decode(Arrangement.self, from: data)
    }

    // MARK: - Orientation

    /// Locked rotation in degrees per display; -1 means unlocked.
    private var rotationLocks: [String: Int] {
        get { defaults.dictionary(forKey: Key.rotationLocks) as? [String: Int] ?? [:] }
        set { defaults.set(newValue, forKey: Key.rotationLocks) }
    }

    public func orientationLock(of display: DisplayInfo) -> OrientationLock {
        switch rotationLocks[display.key] ?? -1 {
        case 90, 270: return .vertical
        case 0, 180: return .horizontal
        default: return .unlocked
        }
    }

    public func setOrientationLock(_ lock: OrientationLock, for display: DisplayInfo) {
        var locks = rotationLocks
        switch lock {
        case .vertical: locks[display.key] = Int(display.rotation) == 270 ? 270 : 90
        case .horizontal: locks[display.key] = Int(display.rotation) == 180 ? 180 : 0
        case .unlocked: locks[display.key] = -1
        }
        rotationLocks = locks
        enforceOrientationLocks()
    }

    /// Turns every display that is on back to its locked orientation. Returns true if one moved.
    @discardableResult
    public func enforceOrientationLocks() -> Bool {
        let locks = rotationLocks
        var moved = false
        for display in system.online() where display.isOn && !display.isVirtual {
            guard let lock = locks[display.key], lock >= 0, Int(display.rotation) != lock else { continue }
            moved = system.setRotation(lock, of: display.id) || moved
        }
        return moved
    }

    // MARK: - Switching

    public func turnOff(_ key: String) throws {
        let all = refresh()
        guard let target = all.first(where: { $0.key == key }) else { throw HushError.unknownDisplay(key) }
        guard target.isActive else { return }
        // Monitors only: a virtual display is no use to someone looking for their windows.
        let others = all.filter { $0.isActive && $0.key != key }
        guard !others.isEmpty else { throw HushError.lastDisplay }

        // Only the first display turned off records the layout, so restoring gets the full one.
        if notOn.isEmpty { saveArrangement(all) }

        let before = origins()
        do {
            if target.isPrimary { try makePrimary((others.first { $0.key == fallbackKey } ?? others[0]).displayID) }
            try system.setEnabled(target.displayID, false)
        } catch {
            try? system.setOrigins(before)
            throw error
        }
        desiredOff.insert(key)
        lastSwitchedKey = key
    }

    @MainActor
    public func turnOn(_ key: String) async throws {
        guard refresh().contains(where: { $0.key == key }) else { throw HushError.unknownDisplay(key) }
        lastSwitchedKey = key
        try await wake([key])
    }

    /// The way back from anything: every display Hush turned off comes back on.
    @MainActor
    public func turnAllOn() async throws {
        try await wake(notOn)
    }

    /// Tries every display even if one fails. One that fails stays in `waking`.
    @MainActor
    private func wake(_ keys: Set<String>) async throws {
        desiredOff.subtract(keys)
        waking.formUnion(keys)
        var firstError: Error?
        for display in refresh() where keys.contains(display.key) && !display.isActive {
            do {
                try system.setEnabled(display.displayID, true)
                guard await waitUntilOn(display.key) else { throw HushError.didNotComeBack(name(of: display)) }
            } catch {
                firstError = firstError ?? error
            }
        }
        refresh() // takes the ones that are on out of `waking`
        if enforceOrientationLocks() { await system.pause(0.8) }
        if notOn.isEmpty { try? restoreArrangement() }
        if let firstError { throw firstError }
    }

    /// Turns displays back off that macOS switched on by itself after sleep. If that would leave
    /// no monitor on, the display stays on and Hush stops wanting it off.
    public func reapplyDesiredState() throws {
        for key in desiredOff {
            guard let display = refresh().first(where: { $0.key == key }), display.isActive else { continue }
            do { try turnOff(key) } catch HushError.lastDisplay { desiredOff.remove(key) }
        }
    }

    // MARK: - Recovery

    /// Hush turned a display off and no other monitor is on any more (unplugged, or the lid closed).
    public var isStranded: Bool {
        let known = refresh()
        return !notOn.isEmpty && !known.contains(where: \.isActive)
    }

    /// Call when displays change: a display that was slow to come back may have arrived, and then
    /// the layout can be restored.
    public func finishLateWakes() {
        let before = waking
        refresh()
        if !before.isEmpty, notOn.isEmpty {
            enforceOrientationLocks()
            try? restoreArrangement()
        }
    }

    /// Call at launch. A logout or restart has already brought every display back, so Hush forgets
    /// what was off instead of turning it off again. A relaunch in the same login keeps it.
    public func beginSession(_ session: String = LoginSession.current) {
        let last = defaults.string(forKey: Key.session)
        defaults.set(session, forKey: Key.session)
        guard let last, last != session else { return }
        desiredOff = []
        waking = []
        defaults.removeObject(forKey: Key.saved)
    }

    // MARK: - Arrangement

    private func origins() -> [CGDirectDisplayID: CGPoint] {
        Dictionary(system.online().filter(\.isOn).map { ($0.id, $0.bounds.origin) }, uniquingKeysWith: { first, _ in first })
    }

    /// The primary display is the one at (0, 0), so shift every display by the new primary's origin.
    private func makePrimary(_ id: CGDirectDisplayID) throws {
        let origins = origins()
        guard let shift = origins[id], shift != .zero else { return }
        try system.setOrigins(origins.mapValues { CGPoint(x: $0.x - shift.x, y: $0.y - shift.y) })
    }

    private func saveArrangement(_ all: [DisplayInfo]) {
        let active = all.filter(\.isActive)
        let arrangement = Arrangement(
            origins: Dictionary(uniqueKeysWithValues: active.map { ($0.key, $0.bounds.origin) }),
            rotations: Dictionary(uniqueKeysWithValues: active.map { ($0.key, $0.rotation) }),
            primaryKey: active.first(where: \.isPrimary)?.key
        )
        defaults.set(try? JSONEncoder().encode(arrangement), forKey: Key.saved)
    }

    /// Puts every display back where it was. Skipped unless all of them are on again,
    /// since a partial layout could leave no display at (0, 0).
    private func restoreArrangement() throws {
        guard let saved = savedArrangement else { return }
        let active = refresh().filter(\.isActive)
        guard Set(saved.origins.keys).isSubset(of: Set(active.map(\.key))) else { return }
        var origins: [CGDirectDisplayID: CGPoint] = [:]
        for display in active { origins[display.displayID] = saved.origins[display.key] }
        try system.setOrigins(origins)
        defaults.removeObject(forKey: Key.saved)
    }

    /// By key, not ID: a display can come back under a new ID.
    @MainActor
    private func waitUntilOn(_ key: String) async -> Bool {
        for _ in 0..<50 {
            if system.online().contains(where: { $0.key == key && $0.isOn }) {
                await system.pause(0.5) // let macOS finish settling
                return true
            }
            await system.pause(0.1)
        }
        return false
    }

    // MARK: - Registry

    /// Merges what macOS reports now into the stored list. A display that is off may vanish from
    /// macOS's lists, so the stored entry (with its last ID and frame) is what lets Hush turn it on.
    @discardableResult
    private func refresh() -> [DisplayInfo] {
        var known: [String: DisplayInfo] = [:]
        if let data = defaults.data(forKey: Key.known),
           let stored = try? JSONDecoder().decode([DisplayInfo].self, from: data) {
            for var display in stored where !display.key.hasPrefix(VirtualDisplay.placeholderPrefix) {
                display.isActive = false
                display.isPrimary = false
                known[display.key] = display
            }
        }
        var locks = rotationLocks
        for now in system.online() {
            guard !now.isVirtual else {
                known[now.key] = nil // stored by a version that took it for a monitor
                continue
            }
            var display = known[now.key] ?? DisplayInfo(key: now.key, displayID: now.id, systemName: "Display \(now.id)",
                                                        bounds: .zero, rotation: 0, isActive: false, isPrimary: false)
            display.displayID = now.id
            display.isActive = now.isOn
            display.isPrimary = now.isOn && now.isPrimary
            if let name = now.name { display.systemName = name }
            if now.isOn {
                display.bounds = now.bounds
                display.rotation = now.rotation
                // First time seen: a display in portrait is locked there, others are left free.
                if locks[now.key] == nil {
                    let degrees = Int(now.rotation)
                    locks[now.key] = degrees == 90 || degrees == 270 ? degrees : -1
                }
            }
            known[now.key] = display
        }
        if locks != rotationLocks { rotationLocks = locks }
        let list = Array(known.values)
        defaults.set(try? JSONEncoder().encode(list), forKey: Key.known)
        let arrived = waking.intersection(list.filter(\.isActive).map(\.key))
        if !arrived.isEmpty { waking.subtract(arrived) }
        return list
    }
}
