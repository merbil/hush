import CoreGraphics
import Foundation
import IOKit

/// DDC/CI over the monitor cable on Apple Silicon: the volume of the monitor's own
/// speakers. Uses the private IOAVService calls (the route m1ddc, MonitorControl and Lunar use),
/// looked up at runtime so a macOS that drops them shows "no DDC" instead of crashing.
public enum DDC {
    public enum VCP: UInt8 {
        case volume = 0x62
        case mute = 0x8D
    }

    public struct Reading {
        public let current: Int
        public let maximum: Int
    }

    // MARK: - Private IOKit calls

    private typealias CreateService = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias TransferI2C = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let symbols: (create: CreateService, read: TransferI2C, write: TransferI2C)? = {
        let handle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let create = dlsym(handle, "IOAVServiceCreateWithService"),
              let read = dlsym(handle, "IOAVServiceReadI2C"),
              let write = dlsym(handle, "IOAVServiceWriteI2C") else { return nil }
        return (unsafeBitCast(create, to: CreateService.self),
                unsafeBitCast(read, to: TransferI2C.self),
                unsafeBitCast(write, to: TransferI2C.self))
    }()

    private static let chipAddress: UInt32 = 0x37
    /// HDMI ports on M1 Pro/Max MacBook Pros go through a MegaChips MCDP29xx converter, which takes
    /// DDC on chip address 0xB7 (as m1ddc and Lunar handle it). Checksums still use 0x6E.
    private static let mcdpChipAddress: UInt32 = 0xB7

    private struct Transport {
        let service: CFTypeRef
        let chip: UInt32
    }
    private static let hostAddress: UInt8 = 0x51

    // MARK: - Finding a display's DDC service

    /// Walks the IOService tree in order. Each external DCPAVServiceProxy follows the framebuffer
    /// (AppleCLCD2) of the display it belongs to, whose DisplayAttributes name that display.
    /// Walking the whole IORegistry takes a moment, so each display's transport is kept until
    /// the displays change.
    private static var cache: [String: Transport] = [:]
    private static let cacheLock = NSLock()

    public static func forgetConnections() {
        cacheLock.withLock { cache = [:] }
    }

    private static func service(for display: DisplayInfo) -> Transport? {
        if let cached = cacheLock.withLock({ cache[display.key] }) { return cached }
        let found = lookUpService(for: display)
        if let found { cacheLock.withLock { cache[display.key] = found } }
        return found
    }

    private static func lookUpService(for display: DisplayInfo) -> Transport? {
        guard let symbols else { return nil }
        // From the stored key ("vendor-model-serial"): macOS reports model 0 for a display that is off.
        let parts = display.key.split(separator: "-")
        guard parts.count >= 3, let model = Int(parts[1]) else { return nil }
        let serial = Int(parts[2]) ?? 0
        var iterator = io_iterator_t()
        guard IORegistryEntryCreateIterator(IORegistryGetRootEntry(kIOMainPortDefault), kIOServicePlane,
                                            IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        var lastAttributes: (model: Int, serial: Int)?
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var nameBuffer = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(entry, &nameBuffer)
            let name = String(cString: nameBuffer)
            if name == "AppleCLCD2" || name == "IOMobileFramebufferShim" {
                if let attributes = IORegistryEntryCreateCFProperty(entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any],
                   let product = attributes["ProductAttributes"] as? [String: Any] {
                    lastAttributes = ((product["ProductID"] as? Int) ?? -1, (product["SerialNumber"] as? Int) ?? -1)
                }
            } else if name == "DCPAVServiceProxy" {
                let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? String
                guard location == "External", let attributes = lastAttributes,
                      attributes.model == model, serial == 0 || attributes.serial == serial else { continue }
                guard let service = symbols.create(kCFAllocatorDefault, entry)?.takeRetainedValue() else { return nil }
                return Transport(service: service, chip: isMCDP(entry) ? mcdpChipAddress : chipAddress)
            }
        }
        return nil
    }

    private static func isMCDP(_ proxy: io_registry_entry_t) -> Bool {
        var parent = io_registry_entry_t()
        guard IORegistryEntryGetParentEntry(proxy, kIOServicePlane, &parent) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(parent) }
        let provider = IORegistryEntryCreateCFProperty(parent, "EPICProviderClass" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
        return provider == "AppleDCPMCDP29XX"
    }

    /// Whether this display's DDC goes through the MCDP29xx HDMI converter.
    public static func isBehindHDMIConverter(_ display: DisplayInfo) -> Bool {
        service(for: display)?.chip == mcdpChipAddress
    }

    /// Whether macOS lists a DDC connection for this display (it may still not answer).
    public static func hasConnection(_ display: DisplayInfo) -> Bool {
        service(for: display) != nil
    }

    // MARK: - Reading and writing

    /// The current and maximum value of a control, or nil when the display doesn't answer.
    /// Same exchange as MonitorControl's Arm64DDC: request on 0x51, reply read from address 0.
    public static func read(_ vcp: VCP, on display: DisplayInfo) -> Reading? {
        guard let symbols, let transport = service(for: display) else { return nil }
        let packet = makePacket([vcp.rawValue], address: hostAddress)
        for _ in 0..<5 {
            sendTwice(packet, over: transport, address: hostAddress, symbols.write)
            usleep(UInt32(ProcessInfo.processInfo.environment["HUSH_DDC_WAIT"].flatMap(Int.init) ?? 50) * 1000)
            // m1ddc reads the reply from 0x51, MonitorControl from 0; try both.
            for replyAddress: UInt32 in [UInt32(hostAddress), 0] {
                var reply = [UInt8](repeating: 0, count: 11)
                guard symbols.read(transport.service, transport.chip, replyAddress, &reply, UInt32(reply.count)) == kIOReturnSuccess
                else { continue }
                if ProcessInfo.processInfo.environment["HUSH_DDC_DEBUG"] != nil {
                    print("  raw \(vcp) @\(replyAddress):", reply.map { String(format: "%02X", $0) }.joined(separator: " "))
                }
                // Get VCP Feature Reply: 6E 88 02 result vcp type maxH maxL curH curL checksum(0x50 ^ …)
                let check = reply[0..<10].reduce(UInt8(0x50)) { $0 ^ $1 }
                if reply[0] == 0x6E, reply[1] == 0x88, reply[2] == 0x02, reply[3] == 0x00, reply[4] == vcp.rawValue,
                   check == reply[10] {
                    return Reading(current: Int(reply[8]) << 8 | Int(reply[9]),
                                   maximum: Int(reply[6]) << 8 | Int(reply[7]))
                }
            }
            usleep(50_000)
        }
        return nil
    }

    @discardableResult
    public static func write(_ vcp: VCP, _ value: Int, on display: DisplayInfo) -> Bool {
        guard let symbols, let transport = service(for: display) else { return false }
        let packet = makePacket([vcp.rawValue, UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)], address: hostAddress)
        return sendTwice(packet, over: transport, address: hostAddress, symbols.write)
    }

    /// Length byte, payload, checksum. A one-byte request (a read) checksums from 0x6E alone.
    private static func makePacket(_ payload: [UInt8], address: UInt8) -> [UInt8] {
        let packet = [UInt8(0x80 | (payload.count + 1)), UInt8(payload.count)] + payload
        let start = payload.count == 1 ? UInt8(chipAddress << 1) : UInt8(chipAddress << 1) ^ address
        return packet + [packet.reduce(start) { $0 ^ $1 }]
    }

    /// Monitors drop single sends, so every packet goes out twice, 10 ms apart (as MonitorControl does).
    @discardableResult
    private static func sendTwice(_ packet: [UInt8], over transport: Transport, address: UInt8, _ write: TransferI2C) -> Bool {
        var ok = false
        for _ in 0..<2 {
            usleep(10_000)
            ok = send(packet, over: transport, address: address, write) || ok
        }
        return ok
    }

    private static func send(_ packet: [UInt8], over transport: Transport, address: UInt8, _ write: TransferI2C) -> Bool {
        var bytes = packet
        let result = write(transport.service, transport.chip, UInt32(address), &bytes, UInt32(bytes.count))
        if ProcessInfo.processInfo.environment["HUSH_DDC_DEBUG"] != nil {
            print(String(format: "  write @chip 0x%02X", transport.chip), bytes.map { String(format: "%02X", $0) }.joined(separator: " "), String(format: "→ 0x%08X", result))
        }
        return result == kIOReturnSuccess
    }
}
