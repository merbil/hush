import AppKit

let app = NSApplication.shared
if let index = CommandLine.arguments.firstIndex(of: "--snapshots"), CommandLine.arguments.count > index + 1 {
    Snapshots.run(into: CommandLine.arguments[index + 1])
    exit(0)
}
if let index = CommandLine.arguments.firstIndex(of: "--icon"), CommandLine.arguments.count > index + 1 {
    MainActor.assumeIsolated { Snapshots.icon(to: CommandLine.arguments[index + 1]) }
    exit(0)
}
#if DEBUG
// For scripts/test-self-update.sh: installs a local DMG over this copy, with no windows.
if let index = CommandLine.arguments.firstIndex(of: "--print-version"), CommandLine.arguments.count > index + 1 {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    exit((try? version.write(toFile: CommandLine.arguments[index + 1], atomically: true, encoding: .utf8)) == nil ? 1 : 0)
}
if let index = CommandLine.arguments.firstIndex(of: "--install-update"), CommandLine.arguments.count > index + 2 {
    app.setActivationPolicy(.prohibited)
    let (dmg, version) = (URL(fileURLWithPath: CommandLine.arguments[index + 1]), CommandLine.arguments[index + 2])
    Task { @MainActor in exit(await UpdateInstaller.testInstall(dmg: dmg, version: version)) }
    app.run()
}
// Quits like an update does while a screen is off: from a task, with waking still to do. No displays touched.
if CommandLine.arguments.contains("--quit-probe") {
    final class Probe: NSObject, NSApplicationDelegate {
        func applicationDidFinishLaunching(_ notification: Notification) {
            Task { @MainActor in Updater.quit() }
        }
        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 200_000_000)
                print("QUIT")
                fflush(stdout)
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }
    let probe = Probe()
    app.delegate = probe
    app.setActivationPolicy(.prohibited)
    app.run()
}
#endif
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
