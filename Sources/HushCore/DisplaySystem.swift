import AppKit
import CoreGraphics
import Foundation

/// One display as macOS reports it right now.
public struct SystemDisplay {
    public var id: CGDirectDisplayID
    public var key: String
    public var name: String?
    public var bounds: CGRect
    public var rotation: Double
    /// On, or on but asleep. macOS calls a sleeping display inactive, but only Hush's off
    /// removes it from the online list.
    public var isOn: Bool
    public var isPrimary: Bool
    /// Not a monitor: the placeholder macOS makes when none is connected, Sidecar, AirPlay,
    /// screen-sharing tools. Nobody can be relied on to see it.
    public var isVirtual: Bool

    public init(id: CGDirectDisplayID, key: String, name: String?, bounds: CGRect, rotation: Double,
                isOn: Bool, isPrimary: Bool, isVirtual: Bool) {
        self.id = id
        self.key = key
        self.name = name
        self.bounds = bounds
        self.rotation = rotation
        self.isOn = isOn
        self.isPrimary = isPrimary
        self.isVirtual = isVirtual
    }
}

/// The macOS calls DisplayController needs. Tests put made-up displays behind it.
public protocol DisplaySystem {
    func online() -> [SystemDisplay]
    func setEnabled(_ id: CGDirectDisplayID, _ enabled: Bool) throws
    func setOrigins(_ origins: [CGDirectDisplayID: CGPoint]) throws
    /// Returns false when this macOS can't rotate that display.
    func setRotation(_ degrees: Int, of id: CGDirectDisplayID) -> Bool
    func pause(_ seconds: Double) async
}

public struct MacDisplaySystem: DisplaySystem {
    public init() {}

    public func online() -> [SystemDisplay] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        let names = screenNames()
        return ids.prefix(Int(count)).map { id in
            let isOn = CGDisplayIsActive(id) != 0 || CGDisplayIsAsleep(id) != 0
            return SystemDisplay(id: id, key: Self.key(for: id), name: names[id], bounds: CGDisplayBounds(id),
                                 rotation: CGDisplayRotation(id), isOn: isOn,
                                 isPrimary: isOn && CGDisplayIsMain(id) != 0, isVirtual: VirtualDisplay.check(id))
        }
    }

    public func setEnabled(_ id: CGDirectDisplayID, _ enabled: Bool) throws {
        guard let configure = PrivateCG.configureDisplayEnabled else { throw HushError.privateAPIMissing }
        try change(enabled ? "turn on" : "turn off") { configure($0, id, enabled) }
    }

    public func setOrigins(_ origins: [CGDirectDisplayID: CGPoint]) throws {
        try change("arrange") { config in
            for (id, origin) in origins {
                let error = CGConfigureDisplayOrigin(config, id, Int32(origin.x), Int32(origin.y))
                if error != .success { return error }
            }
            return .success
        }
    }

    public func setRotation(_ degrees: Int, of id: CGDirectDisplayID) -> Bool {
        MonitorPanel.setRotation(degrees, of: id)
    }

    public func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// For this login session only: a logout or restart always brings every display back.
    private func change(_ step: String, _ body: (CGDisplayConfigRef?) -> CGError) throws {
        var config: CGDisplayConfigRef?
        var error = CGBeginDisplayConfiguration(&config)
        guard error == .success else { throw HushError.coreGraphics(step, error) }
        error = body(config)
        guard error == .success else {
            CGCancelDisplayConfiguration(config)
            throw HushError.coreGraphics(step, error)
        }
        error = CGCompleteDisplayConfiguration(config, .forSession)
        guard error == .success else { throw HushError.coreGraphics(step, error) }
    }

    private static func key(for id: CGDirectDisplayID) -> String {
        let serial = CGDisplaySerialNumber(id)
        let base = "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))"
        // Two identical monitors without serials can only be told apart by their ID.
        return serial == 0 ? "\(base)-id\(id)" : "\(base)-\(serial)"
    }

    private func screenNames() -> [CGDirectDisplayID: String] {
        var names: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                names[number.uint32Value] = screen.localizedName
            }
        }
        return names
    }
}
