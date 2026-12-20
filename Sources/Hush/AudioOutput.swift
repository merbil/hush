import CoreAudio
import Foundation

/// Whether the Mac's sound goes to a monitor's speakers. macOS can't change their volume, Hush can.
enum AudioOutput {
    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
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
}
