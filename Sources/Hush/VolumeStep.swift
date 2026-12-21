import CoreAudio
import Foundation

/// How much one press of a volume key changes the sound, in percent. Set in Settings.
enum VolumeStep: String {
    /// Headphones, AirPods, the Mac's own speakers.
    case output = "outputVolumeStep"
    /// A monitor's own speakers.
    case monitor = "monitorVolumeStep"

    static let range = 1...10

    var standard: Int {
        switch self {
        case .output: return 6 // about macOS's own step
        case .monitor: return 1
        }
    }

    func percent(in defaults: UserDefaults = .standard) -> Int {
        guard let saved = defaults.object(forKey: rawValue) as? Int else { return standard }
        return min(Self.range.upperBound, max(Self.range.lowerBound, saved))
    }
}

/// The volume box in Settings: shows the current output's level and changes it like the keys do.
struct VolumePad {
    let model: OSD.Model
    /// Reads the current output into the model. False when Hush can't change it.
    var refresh: () -> Bool
    var press: (MediaKeys.Key) -> Void
}

/// Some outputs only take coarse levels: AirPods snap to 16. A small step would then snap back and
/// never get anywhere, so this remembers the level Hush asked for until something else changes it.
struct VolumeMemory {
    private var device: AudioDeviceID?
    private var asked = 0
    private var answered: Float = 0

    /// The level to step from, 0 to 100, given what the device reports now.
    func level(of device: AudioDeviceID, reported: Float) -> Int {
        device == self.device && abs(reported - answered) < 0.001 ? asked : Int((reported * 100).rounded())
    }

    mutating func remember(_ level: Int, of device: AudioDeviceID, reported: Float) {
        self.device = device
        asked = level
        answered = reported
    }
}
