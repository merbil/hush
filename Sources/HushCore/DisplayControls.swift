import Foundation

/// Volume of a monitor's own speakers, over DDC. The monitor often can't be read back (not through
/// an HDMI converter), so Hush keeps the level itself.
public final class DisplayControls {
    private let defaults: UserDefaults
    /// DDC sends sleep between packets, so they run off the main thread, in order.
    private let ddcQueue = DispatchQueue(label: "hush.ddc")

    private enum Key {
        static let volume = "volumeLevels"
        static let muted = "mutedDisplays"
    }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func supportsVolume(_ display: DisplayInfo) -> Bool { DDC.hasConnection(display) }

    /// Starts at 15 until Hush has set it: the monitor can't report its level over HDMI.
    public func volume(of display: DisplayInfo) -> Int {
        (defaults.dictionary(forKey: Key.volume) as? [String: Int])?[display.key] ?? 15
    }

    public func isMuted(_ display: DisplayInfo) -> Bool {
        (defaults.stringArray(forKey: Key.muted) ?? []).contains(display.key)
    }

    @discardableResult
    public func adjustVolume(_ display: DisplayInfo, by step: Int) -> Int {
        let value = min(100, max(0, volume(of: display) + step))
        var levels = defaults.dictionary(forKey: Key.volume) as? [String: Int] ?? [:]
        levels[display.key] = value
        defaults.set(levels, forKey: Key.volume)
        let wasMuted = isMuted(display)
        if wasMuted { setMuted(display, false) }
        ddcQueue.async {
            if wasMuted { DDC.write(.mute, 2, on: display) }
            DDC.write(.volume, value, on: display)
        }
        return value
    }

    /// Returns true when the display is now muted.
    @discardableResult
    public func toggleMute(_ display: DisplayInfo) -> Bool {
        let muted = !isMuted(display)
        setMuted(display, muted)
        ddcQueue.async { DDC.write(.mute, muted ? 1 : 2, on: display) } // MCCS: 1 = mute, 2 = unmute
        return muted
    }

    private func setMuted(_ display: DisplayInfo, _ muted: Bool) {
        var list = Set(defaults.stringArray(forKey: Key.muted) ?? [])
        if muted { list.insert(display.key) } else { list.remove(display.key) }
        defaults.set(Array(list), forKey: Key.muted)
    }
}
