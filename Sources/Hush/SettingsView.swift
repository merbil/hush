import HushCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let controller: DisplayController
    let volume: VolumePad
    @State var tab: Int

    init(controller: DisplayController, volume: VolumePad, tab: Int = 0) {
        self.controller = controller
        self.volume = volume
        _tab = State(initialValue: tab)
    }

    var body: some View {
        // One fixed size for every tab, so switching tabs never resizes or clips the window.
        TabView(selection: $tab) {
            GeneralTab(volume: volume).tabItem { Label("General", systemImage: "gearshape") }.tag(0)
            DisplaysTab(controller: controller).tabItem { Label("Displays", systemImage: "display.2") }.tag(1)
            AboutTab().tabItem { Label("About", systemImage: "info.circle") }.tag(2)
        }
        .formStyle(.grouped)
        .padding(12)
        .frame(width: 600, height: 700)
    }
}

private struct GeneralTab: View {
    let volume: VolumePad
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @AppStorage(AppDelegate.showLabelKey) private var showLabel = false
    @State private var loginError: String?

    var body: some View {
        Form {
            Toggle("Launch at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        loginError = nil
                    } catch {
                        loginError = error.localizedDescription
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            Section {
                Toggle("Show \"1 off\" next to the menu bar icon", isOn: $showLabel)
            } footer: {
                Text("Option-click the icon to switch the last screen you used Hush on.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Use Hush for the volume keys", isOn: $mediaKeys)
                if mediaKeys {
                    LabeledContent("Accessibility") {
                        if hasPermission {
                            Text("Allowed").foregroundStyle(.secondary)
                        } else {
                            Button("Allow…") {
                                MediaKeys.askForPermission()
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                            }
                        }
                    }
                }
                if mediaKeys {
                    Toggle("Play sound when volume changes", isOn: $volumeSound)
                    VolumeStepPanel(pad: volume)
                }
                if let rival = rivalApp {
                    Text("\(rival) is running and uses the same keys. Quit it so the two don't fight.")
                        .font(.caption).foregroundStyle(.orange)
                }
            } footer: {
                Text("The percentages are how much one press changes the sound. A monitor's speakers only work if the monitor accepts volume commands.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            UpdateSection()
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            hasPermission = MediaKeys.hasPermission
            rivalApp = Self.runningRival()
        }
    }

    @AppStorage(AppDelegate.mediaKeysKey) private var mediaKeys = true
    @AppStorage(AppDelegate.volumeSoundKey) private var volumeSound = true
    @State private var hasPermission = MediaKeys.hasPermission
    @State private var rivalApp: String? = GeneralTab.runningRival()

    private static func runningRival() -> String? {
        let rivals = ["fyi.lunar.Lunar": "Lunar", "me.guillaumeb.MonitorControl": "MonitorControl"]
        return NSWorkspace.shared.runningApplications.lazy.compactMap { $0.bundleIdentifier.flatMap { rivals[$0] } }.first
    }
}

private struct UpdateSection: View {
    @Bindable private var updater = Updater.shared

    var body: some View {
        Section {
            Toggle("Check for updates automatically", isOn: $updater.automaticChecks)
            LabeledContent(status) {
                if updater.offersInstall {
                    Button("Update") { Task { await updater.install() } }.disabled(updater.isWorking)
                } else if updater.available != nil {
                    Button("Download") { updater.download() }
                } else {
                    Button("Check Now") { Task { await updater.check() } }.disabled(updater.state == .checking)
                }
            }
        } footer: {
            Text(updater.notice ?? "Asks GitHub once a day. Updating wakes every screen and reopens Hush.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var status: String {
        if let progress = updater.state.progressText { return progress }
        if let release = updater.available { return "Hush \(release.version) is out" }
        switch updater.state {
        case .checking: return "Checking…"
        case .failed: return "Couldn't check for updates"
        case .upToDate: return "Hush \(updater.currentVersion) is the latest version"
        default: return "Hush \(updater.currentVersion)"
        }
    }
}

/// The two steps with the volume box beside them, to try them on the sound that's playing.
private struct VolumeStepPanel: View {
    let pad: VolumePad
    @State private var canChange = false

    var body: some View {
        HStack(spacing: 20) {
            VStack(spacing: 14) {
                VolumeStepRow(title: "Headphones and Mac speakers", tip: "like macOS", step: .output)
                Divider()
                VolumeStepRow(title: "Monitor speakers", tip: "monitors get loud fast", step: .monitor)
            }
            if canChange {
                VStack(spacing: 10) {
                    OSDView(model: pad.model).scaleEffect(0.78).frame(width: OSD.size * 0.78, height: OSD.size * 0.78)
                    HStack(spacing: 8) {
                        Button { pad.press(.volumeDown) } label: { Label("Down", systemImage: "speaker.wave.1") }
                        Button { pad.press(.volumeUp) } label: { Label("Up", systemImage: "speaker.wave.3") }
                    }
                    .buttonStyle(SoftButton())
                }
            }
        }
        .padding(.vertical, 8)
        .onAppear { canChange = pad.refresh() }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in canChange = pad.refresh() }
    }
}

/// How much one press changes the sound, with the default as a tip under it.
private struct VolumeStepRow: View {
    let title: String
    let tip: String
    let step: VolumeStep
    @AppStorage private var percent: Int

    init(title: String, tip: String, step: VolumeStep) {
        self.title = title
        self.tip = tip
        self.step = step
        _percent = AppStorage(wrappedValue: step.standard, step.rawValue)
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text("Default: \(step.standard)%, \(tip)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text("\(percent)%").fontWeight(.medium).monospacedDigit()
                .contentTransition(.numericText()).animation(.snappy(duration: 0.12), value: percent)
            Button { change(-1) } label: { Image(systemName: "minus").frame(width: 12, height: 14) }
            Button { change(1) } label: { Image(systemName: "plus").frame(width: 12, height: 14) }
        }
        .buttonStyle(SoftButton())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), change per press")
        .accessibilityValue("\(percent) percent")
        .accessibilityAdjustableAction { change($0 == .increment ? 1 : -1) }
    }

    private func change(_ by: Int) {
        percent = min(VolumeStep.range.upperBound, max(VolumeStep.range.lowerBound, percent + by))
    }
}

/// A flat, rounded button with a thin outline.
private struct SoftButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9).frame(height: 28)
            .background(shape.fill(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.04)))
            .overlay(shape.strokeBorder(Color.primary.opacity(0.18)))
            .contentShape(shape)
    }
}

/// What the app is, where to find it, and the way to quit it: the menu has neither.
private struct AboutTab: View {
    private let links = [("Website", "https://merterbil.com/hush/"), ("Why I built it", "https://merterbil.com/projects/hush/"),
                         ("GitHub", "https://github.com/merbil/hush"), ("Support me on Ko-fi", "https://ko-fi.com/merterbil")]

    var body: some View {
        VStack(spacing: 6) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112).accessibilityHidden(true)
            Text("Hush").font(.system(size: 24, weight: .bold))
            Text("Version \(Updater.shared.currentVersion) · Made by Mert Erbil").foregroundStyle(.secondary)
            HStack(spacing: 16) {
                ForEach(links, id: \.0) { link in Link(link.0, destination: URL(string: link.1)!) }
            }
            .padding(.top, 10)
            Spacer()
            Button("Quit Hush") { NSApp.terminate(nil) }.keyboardShortcut("q")
            Text("Quitting wakes every screen.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct DisplaysTab: View {
    let controller: DisplayController
    @State private var displays: [DisplayInfo] = []
    @State private var names: [String: String] = [:]
    @State private var fallback: String = ""
    @State private var locks: [String: OrientationLock] = [:]

    var body: some View {
        Form {
            Section {
                ArrangementPreview(displays: displays, names: names)
                    .frame(height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(-10) // out to the edges of its card
            }
            ForEach(displays) { display in
                Section(display.systemName) {
                    TextField("Name", text: Binding(
                        get: { names[display.key] ?? "" },
                        set: { names[display.key] = $0; save() }
                    ), prompt: Text(display.systemName))
                    Picker("Orientation", selection: Binding(
                        get: { locks[display.key] ?? .unlocked },
                        set: { locks[display.key] = $0; controller.setOrientationLock($0, for: display) }
                    )) {
                        Text("Locked vertical").tag(OrientationLock.vertical)
                        Text("Locked horizontal").tag(OrientationLock.horizontal)
                        Text("Not locked").tag(OrientationLock.unlocked)
                    }
                }
            }
            Picker("Stays on when the primary turns off", selection: Binding(
                get: { fallback },
                set: { fallback = $0; controller.fallbackKey = $0.isEmpty ? nil : $0 }
            )) {
                Text("Any other screen").tag("")
                ForEach(displays) { display in
                    Text(names[display.key].flatMap { $0.isEmpty ? nil : $0 } ?? display.systemName).tag(display.key)
                }
            }
        }
        .onAppear {
            names = controller.customNames
            fallback = controller.fallbackKey ?? ""
            readDisplays()
        }
        // Screens turn on and off while this is open; wait until macOS has settled them.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .seconds(1), scheduler: RunLoop.main)) { _ in readDisplays() }
    }

    private func readDisplays() {
        displays = controller.displays()
        locks = Dictionary(uniqueKeysWithValues: displays.map { ($0.key, controller.orientationLock(of: $0)) })
    }

    private func save() {
        controller.customNames = names.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

/// The displays as macOS arranges them, scaled to fit, as a small night scene: the displays that
/// are on have open eyes, the ones Hush turned off are asleep.
private struct ArrangementPreview: View {
    let displays: [DisplayInfo]
    let names: [String: String]

    var body: some View {
        GeometryReader { geo in
            let frames = displays.map(\.bounds).filter { !$0.isEmpty }
            let union = frames.dropFirst().reduce(frames.first ?? .zero) { $0.union($1) }
            let scale = union.isEmpty ? 0 : min((geo.size.width - 40) / union.width, (geo.size.height - 24) / union.height)
            let offsetX = (geo.size.width - union.width * scale) / 2
            let offsetY = (geo.size.height - union.height * scale) / 2
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(LinearGradient(colors: [HushPalette.night, HushPalette.ink], startPoint: .top, endPoint: .bottom))
                ForEach(displays.filter { !$0.bounds.isEmpty }) { display in
                    let frame = display.bounds
                    let isOn = display.isActive
                    let name = names[display.key].flatMap { $0.isEmpty ? nil : $0 } ?? display.systemName
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(HushPalette.eye.opacity(isOn ? 0.14 : 0.05))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(HushPalette.eye.opacity(isOn ? 0.5 : 0.2), lineWidth: 1.5))
                        HushFace(mood: isOn ? .awake : .asleep, portrait: frame.height > frame.width)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(14).padding(.bottom, 10)
                        Text(name)
                            .font(.system(size: 10)).foregroundStyle(HushPalette.eye.opacity(0.85))
                            .lineLimit(1).padding(5)
                    }
                    .frame(width: frame.width * scale - 4, height: frame.height * scale)
                    .offset(x: offsetX + (frame.minX - union.minX) * scale,
                            y: offsetY + (frame.minY - union.minY) * scale)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(displays.map { "\(names[$0.key] ?? $0.systemName) is \($0.isActive ? "on" : "napping")" }.joined(separator: ", "))
    }
}
