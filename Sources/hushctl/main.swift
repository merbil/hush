import AppKit
import Foundation
import HushCore

// hushctl: the spec's first step. Proves a display can go off and on reliably before the app
// is trusted with it. Shares Hush's settings, so names and saved layouts are the same.

let usage = """
usage:
  hushctl list                 every display, with its number
  hushctl off <number> [--keep]
                               turn a display off; it comes back after 15 s unless --keep
  hushctl on <number>          turn a display back on and restore the layout
  hushctl all-on               turn every display Hush turned off back on
  hushctl ddc                  which displays answer DDC, with their volume (read-only)
  hushctl volume <number> <0-100>
"""

_ = NSApplication.shared // NSScreen needs the app object for display names
let controller = DisplayController(defaults: UserDefaults(suiteName: "com.merterbil.hush")!)
var args = Array(CommandLine.arguments.dropFirst())

func pick(_ argument: String?) -> DisplayInfo {
    // A name ("ultrafine") is safer than a number: numbers follow the list order, which changes
    // when a display turns off or becomes primary.
    let list = controller.displays()
    if let argument, let number = Int(argument), list.indices.contains(number - 1) { return list[number - 1] }
    if let argument, let match = list.first(where: { controller.name(of: $0).localizedCaseInsensitiveContains(argument) }) {
        return match
    }
    FileHandle.standardError.write("Give a display number or part of its name from `hushctl list`.\n".data(using: .utf8)!)
    exit(2)
}

func fail(_ error: Error) -> Never {
    FileHandle.standardError.write("error: \(error.localizedDescription)\n".data(using: .utf8)!)
    exit(1)
}

switch args.first {
case "list":
    for (index, display) in controller.displays().enumerated() {
        let state = display.isActive ? "on " : "off"
        let primary = (display.isPrimary ? "  primary" : "") + "  lock: \(controller.orientationLock(of: display).rawValue)"
        let frame = display.bounds
        print("\(index + 1)  \(state)  \(controller.name(of: display))  "
              + "\(Int(frame.width))x\(Int(frame.height)) at \(Int(frame.minX)),\(Int(frame.minY))"
              + "  [\(display.key)]\(primary)")
    }
case "off":
    let display = pick(args.dropFirst().first)
    do { try controller.turnOff(display.key) } catch { fail(error) }
    try? await Task.sleep(nanoseconds: 800_000_000)
    controller.enforceOrientationLocks()
    print("\(controller.name(of: display)) is off.")
    if !args.contains("--keep") {
        print("Turning it back on in 15 s (pass --keep to leave it off)…")
        try? await Task.sleep(nanoseconds: 15_000_000_000)
        do { try await controller.turnOn(display.key) } catch { fail(error) }
        print("Back on.")
    }
case "on":
    let display = pick(args.dropFirst().first)
    do { try await controller.turnOn(display.key) } catch { fail(error) }
    print("\(controller.name(of: display)) is on.")
case "all-on":
    do { try await controller.turnAllOn() } catch { fail(error) }
    print("All displays on.")
case "ddc":
    for (index, display) in controller.displays().enumerated() {
        let volume = DDC.read(.volume, on: display).map { "\($0.current)/\($0.maximum)" } ?? "no answer"
        let link = !DDC.hasConnection(display) ? "no connection"
            : DDC.isBehindHDMIConverter(display) ? "via HDMI converter" : "connection found"
        print("\(index + 1)  \(controller.name(of: display))  [\(link)]  volume: \(volume)")
    }
case "volume":
    let display = pick(args.dropFirst().first)
    guard let value = args.dropFirst(2).first.flatMap(Int.init), (0...100).contains(value) else { print(usage); exit(2) }
    let ok = DDC.write(.volume, value, on: display)
    print(ok ? "Sent volume \(value) to \(controller.name(of: display))." : "error: \(controller.name(of: display)) has no DDC connection")
default:
    print(usage)
}
