import CoreGraphics
import Foundation
import ObjectiveC
import Darwin
import Security

/// The one undocumented call Hush needs: turning a display off and on without unplugging it.
/// Looked up at runtime so a macOS update that removes it shows an error instead of crashing.
enum PrivateCG {
    typealias ConfigureDisplayEnabled = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError

    static let configureDisplayEnabled: ConfigureDisplayEnabled? = {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        for name in ["SLSConfigureDisplayEnabled", "CGSConfigureDisplayEnabled"] {
            if let symbol = dlsym(defaultHandle, name) {
                return unsafeBitCast(symbol, to: ConfigureDisplayEnabled.self)
            }
        }
        return nil
    }()
}

/// Rotation, from the private MonitorPanel framework behind System Settings > Displays
/// (the same route displayplacer uses). Looked up at runtime; missing means "can't lock".
enum MonitorPanel {
    private typealias SetOrientation = @convention(c) (AnyObject, Selector, Int32) -> Void

    private static let loaded: Bool = {
        dlopen("/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel", RTLD_NOW) != nil
    }()

    private static func display(_ id: CGDirectDisplayID) -> NSObject? {
        guard loaded, let managerClass = NSClassFromString("MPDisplayMgr") as? NSObject.Type else { return nil }
        let displays = managerClass.init().value(forKey: "displays") as? [NSObject] ?? []
        return displays.first { ($0.value(forKey: "displayID") as? NSNumber)?.uint32Value == id }
    }

    /// Returns false when this macOS can't rotate that display.
    @discardableResult
    static func setRotation(_ degrees: Int, of id: CGDirectDisplayID) -> Bool {
        guard let display = display(id),
              (display.value(forKey: "canChangeOrientation") as? Bool) == true,
              let method = class_getInstanceMethod(type(of: display), NSSelectorFromString("setOrientation:"))
        else { return false }
        let set = unsafeBitCast(method_getImplementation(method), to: SetOrientation.self)
        set(display, NSSelectorFromString("setOrientation:"), Int32(degrees))
        return true
    }
}

/// Tells monitors from displays that only exist in software.
enum VirtualDisplay {
    private typealias CreateInfo = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?

    /// Vendor "unkn", model "virt": the placeholder macOS shows itself when no monitor is connected.
    static let placeholderPrefix = "1970170734-1986622068-"

    private static let createInfo: CreateInfo? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_NOW),
              let symbol = dlsym(handle, "CoreDisplay_DisplayCreateInfoDictionary") else { return nil }
        return unsafeBitCast(symbol, to: CreateInfo.self)
    }()

    static func check(_ id: CGDirectDisplayID) -> Bool {
        if CGDisplayVendorNumber(id) == 1_970_170_734 && CGDisplayModelNumber(id) == 1_986_622_068 { return true }
        let info = createInfo?(id)?.takeRetainedValue() as? [String: Any]
        return info?["kCGDisplayIsVirtualDevice"] as? Bool == true || info?["kCGDisplayIsAirPlay"] as? Bool == true
    }
}

/// Names the current login, so Hush can tell a relaunch from a logout or restart.
public enum LoginSession {
    public static var current: String {
        var size = 0
        sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0)
        var boot = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("kern.bootsessionuuid", &boot, &size, nil, 0)
        var session = SecuritySessionId()
        var attributes = SessionAttributeBits()
        SessionGetInfo(callerSecuritySession, &session, &attributes)
        return "\(String(cString: boot))-\(session)"
    }
}
