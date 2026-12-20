import CoreGraphics
import Foundation

/// A display Hush has seen. Matched by vendor, model and serial (`key`), never by index,
/// because display IDs and order can change after a reconnect.
public struct DisplayInfo: Codable, Hashable, Identifiable {
    public var key: String
    public var displayID: CGDirectDisplayID
    public var systemName: String
    /// Last known frame, kept so a display that is off can still be drawn in Settings.
    public var bounds: CGRect
    public var rotation: Double
    public var isActive: Bool
    public var isPrimary: Bool

    public var id: String { key }
}

/// Where every display sat before Hush turned one off.
public struct Arrangement: Codable, Equatable {
    public var origins: [String: CGPoint]
    public var rotations: [String: Double]
    public var primaryKey: String?
}

/// How a display's orientation is held. Hush turns it back if macOS rotates it (macOS flips a
/// portrait display to landscape when the main display turns off).
public enum OrientationLock: String, CaseIterable, Identifiable {
    case vertical, horizontal, unlocked
    public var id: String { rawValue }
}

public enum HushError: LocalizedError {
    case lastDisplay
    case unknownDisplay(String)
    case privateAPIMissing
    case coreGraphics(String, CGError)
    case didNotComeBack(String)

    public var errorDescription: String? {
        switch self {
        case .lastDisplay: return "Can't turn off the last screen"
        case .unknownDisplay(let name): return "\(name) isn't connected"
        case .privateAPIMissing: return "This macOS version can't turn displays off"
        case .coreGraphics(let step, let error): return "macOS refused (\(step), error \(error.rawValue))"
        case .didNotComeBack(let name): return "\(name) didn't come back on"
        }
    }
}
