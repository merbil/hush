import AudioToolbox
import CoreAudio
import Foundation

/// Where the Mac's sound goes, and the volume of outputs macOS can change (headphones, Mac speakers).
/// A monitor's speakers aren't among them: DisplayControls handles those.
enum AudioOutput {
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static var defaultDevice: AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var where_ = address(kAudioHardwarePropertyDefaultOutputDevice)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &where_, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return device
    }

    static func name(of device: AudioDeviceID) -> String? {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var where_ = address(kAudioObjectPropertyName)
        guard AudioObjectGetPropertyData(device, &where_, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    /// The output device's name when it is a monitor's speakers (HDMI or DisplayPort), else nil.
    /// macOS names that device after the monitor (for example "LG ULTRAFINE").
    static func monitorName() -> String? {
        guard let device = defaultDevice else { return nil }
        var transport = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var where_ = address(kAudioDevicePropertyTransportType)
        guard AudioObjectGetPropertyData(device, &where_, 0, nil, &size, &transport) == noErr,
              transport == kAudioDeviceTransportTypeHDMI || transport == kAudioDeviceTransportTypeDisplayPort
        else { return nil }
        return name(of: device)
    }

    // MARK: - Volume of an output macOS can change

    private static let volumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    private static let muteAddress = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)

    private static func isSettable(_ device: AudioDeviceID, _ property: AudioObjectPropertyAddress) -> Bool {
        var where_ = property
        var settable = DarwinBoolean(false)
        return AudioObjectHasProperty(device, &where_)
            && AudioObjectIsPropertySettable(device, &where_, &settable) == noErr && settable.boolValue
    }

    /// 0 to 1, or nil when macOS can't change this output's volume.
    static func volume(of device: AudioDeviceID) -> Float? {
        guard isSettable(device, volumeAddress) else { return nil }
        var where_ = volumeAddress
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &where_, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    static func setVolume(_ volume: Float, of device: AudioDeviceID) -> Bool {
        var where_ = volumeAddress
        var value = Float32(min(1, max(0, volume)))
        return AudioObjectSetPropertyData(device, &where_, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    /// Nil when this output has no mute switch.
    static func isMuted(_ device: AudioDeviceID) -> Bool? {
        guard isSettable(device, muteAddress) else { return nil }
        var where_ = muteAddress
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &where_, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    static func setMuted(_ muted: Bool, of device: AudioDeviceID) -> Bool {
        var where_ = muteAddress
        var value = UInt32(muted ? 1 : 0)
        return AudioObjectSetPropertyData(device, &where_, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    /// The next level on macOS's own scale: 16 steps, or 64 when `fine`.
    static func step(from volume: Float, up: Bool, fine: Bool) -> Float {
        let steps: Float = fine ? 64 : 16
        return min(steps, max(0, (volume * steps).rounded() + (up ? 1 : -1))) / steps
    }
}
