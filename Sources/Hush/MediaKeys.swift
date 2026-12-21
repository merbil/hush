import AppKit
import ApplicationServices

/// Catches the volume keys with an event tap. Needs the Accessibility permission;
/// without it the tap can't be created and the keys keep doing what macOS does.
final class MediaKeys {
    enum Key {
        case volumeUp, volumeDown, mute
    }

    /// Return true to swallow the key (Hush handled it), false to let macOS have it.
    /// `fine` is ⇧⌥ held: quarter steps, as macOS does.
    var handler: (Key, _ fine: Bool) -> Bool = { _, _ in false }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    static var hasPermission: Bool { AXIsProcessTrusted() }

    /// Shows macOS's "allow Hush to control this computer" prompt.
    static func askForPermission() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil, Self.hasPermission else { return isRunning }
        // Only system-defined events (14), which carry the media keys. Hush never sees typing.
        let mask = CGEventMask(1 << 14)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, userInfo in
            let me = Unmanaged<MediaKeys>.fromOpaque(userInfo!).takeUnretainedValue()
            return me.handle(type, event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// macOS can drop the tap (after sleep, or when it decides the tap is too slow) without
    /// telling the app. Recreates it when it's gone or switched off. Returns whether it runs now.
    @discardableResult
    func ensureRunning() -> Bool {
        if let tap, CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap: tap) { return true }
        stop()
        return start()
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        let keyCode = Int((ns.data1 & 0xFFFF_0000) >> 16)
        let isDown = ((ns.data1 & 0xFF00) >> 8) == 0xA
        let key: Key?
        switch keyCode {
        case 0: key = .volumeUp        // NX_KEYTYPE_SOUND_UP
        case 1: key = .volumeDown      // NX_KEYTYPE_SOUND_DOWN
        case 7: key = .mute            // NX_KEYTYPE_MUTE
        default: key = nil
        }
        guard let key else { return Unmanaged.passUnretained(event) }
        // Act on key down; swallow the matching key up too, so macOS doesn't act on half a press.
        if isDown {
            // ⌥ alone opens macOS's Sound settings; leave that be.
            let option = event.flags.contains(.maskAlternate), shift = event.flags.contains(.maskShift)
            guard !option || shift, handler(key, option && shift) else { return Unmanaged.passUnretained(event) }
            claimed.insert(keyCode)
            return nil
        }
        return claimed.remove(keyCode) != nil ? nil : Unmanaged.passUnretained(event)
    }

    private var claimed: Set<Int> = []
}
