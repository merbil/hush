import AppKit
import HushCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let controller = DisplayController(defaults: .standard)
    let controls = DisplayControls(defaults: .standard)
    let mediaKeys = MediaKeys()
    private let osd = OSD()
    private var permissionPoll: Timer?
    private var keyWatchdog: Timer?
    private var volumeMemory = VolumeMemory()
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let revertPanel = RevertPanel()
    private let wakeAllPanel = RevertPanel()
    private var settingsWindow: NSWindow?
    private var busy = false
    /// Shown in the menu's status line instead of an alert: an alert could land on a screen nobody sees.
    private var errorMessage: String?
    private var errorDetail = ""
    private var errorClear: DispatchWorkItem?
    private var settleCheck: DispatchWorkItem?
    private var rescueCheck: DispatchWorkItem?
    /// The display that is off but not confirmed yet: "Keep it off?" is open or about to be.
    private var unanswered: String?

    static let showLabelKey = "showMenuBarLabel"
    static let mediaKeysKey = "mediaKeysEnabled"
    static let volumeSoundKey = "volumeFeedbackSound"
    /// macOS's own volume "pop", played on the output being changed.
    private let volumeSound = NSSound(contentsOfFile:
        "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff", byReference: true)

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        menu.delegate = self

        controller.beginSession()
        Updater.shared.start()

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        UserDefaults.standard.register(defaults: [Self.mediaKeysKey: true, Self.volumeSoundKey: true])
        UserDefaults.standard.addObserver(self, forKeyPath: Self.showLabelKey, options: [], context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: Self.mediaKeysKey, options: [], context: nil)

        updateIcon()
        reapply(after: 1)
        rescue(after: 5)
        mediaKeys.handler = { [weak self] key, fine in self?.handleMediaKey(key, fine: fine) ?? false }
        updateMediaKeys(askIfNeeded: !UserDefaults.standard.bool(forKey: "askedForAccessibility"))
    }

    /// Quitting wakes every screen: without Hush running, nothing else would bring them back.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard controller.displays().contains(where: { !$0.isActive }) else { return .terminateNow }
        closeQuestion()
        Task { @MainActor in
            while busy { try? await Task.sleep(nanoseconds: 100_000_000) }
            busy = true
            closeQuestion()
            try? await controller.turnAllOn()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == Self.mediaKeysKey { updateMediaKeys(askIfNeeded: true) }
        updateIcon()
    }

    // MARK: - Volume keys

    /// Starts or stops the key tap to match the setting. Without the Accessibility permission it
    /// asks once, then checks back every few seconds until it's granted.
    func updateMediaKeys(askIfNeeded: Bool) {
        guard UserDefaults.standard.bool(forKey: Self.mediaKeysKey) else {
            mediaKeys.stop()
            permissionPoll?.invalidate()
            keyWatchdog?.invalidate()
            return
        }
        if mediaKeys.start() {
            permissionPoll?.invalidate()
            startKeyWatchdog()
            return
        }
        if askIfNeeded {
            UserDefaults.standard.set(true, forKey: "askedForAccessibility")
            MediaKeys.askForPermission()
        }
        permissionPoll?.invalidate()
        permissionPoll = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] timer in
            guard let self, MediaKeys.hasPermission else { return }
            timer.invalidate()
            self.mediaKeys.start()
            self.startKeyWatchdog()
        }
    }

    /// Checks every few seconds that the key tap is still alive; macOS drops it after sleep.
    private func startKeyWatchdog() {
        keyWatchdog?.invalidate()
        keyWatchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, UserDefaults.standard.bool(forKey: Self.mediaKeysKey), MediaKeys.hasPermission else { return }
            self.mediaKeys.ensureRunning()
        }
    }

    /// Shows Hush's volume box for every output. Returns false, leaving the key to macOS, only
    /// when neither the monitor nor macOS lets Hush change the volume.
    private func handleMediaKey(_ key: MediaKeys.Key, fine: Bool) -> Bool {
        changeMonitorVolume(key, fine: fine) || changeOutputVolume(key, fine: fine)
    }

    private lazy var volumePad = VolumePad(model: osd.model,
                                           refresh: { [weak self] in self?.readVolume() ?? false },
                                           press: { [weak self] key in _ = self?.handleMediaKey(key, fine: false) })

    /// Puts the current output's level in the volume box without changing it.
    private func readVolume() -> Bool {
        let level: Int, muted: Bool, name: String
        if let display = monitorPlayingSound() {
            (level, muted, name) = (controls.volume(of: display), controls.isMuted(display), controller.name(of: display))
        } else if let device = AudioOutput.defaultDevice, let volume = AudioOutput.volume(of: device) {
            (level, muted, name) = (volumeMemory.level(of: device, reported: volume), AudioOutput.isMuted(device) == true,
                                    AudioOutput.name(of: device) ?? "Sound")
        } else {
            return false
        }
        osd.model.level = level
        osd.model.kind = muted ? .muted : .volume
        osd.model.screenName = name
        return true
    }

    /// The monitor whose speakers play the sound, if Hush can change their volume.
    private func monitorPlayingSound() -> DisplayInfo? {
        guard let output = AudioOutput.monitorName(),
              let display = controller.displays().first(where: { $0.isActive && $0.systemName == output }),
              controls.supportsVolume(display) else { return nil }
        return display
    }

    /// Headphones, AirPods, the Mac's own speakers: set through macOS, shown on the screen in use.
    private func changeOutputVolume(_ key: MediaKeys.Key, fine: Bool) -> Bool {
        let pointer = NSEvent.mouseLocation
        guard let device = AudioOutput.defaultDevice, let volume = AudioOutput.volume(of: device),
              let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main
        else { return false }
        let name = AudioOutput.name(of: device) ?? "Sound"
        let level = volumeMemory.level(of: device, reported: volume)
        let wasMuted = AudioOutput.isMuted(device)
        if key == .mute {
            guard let wasMuted, AudioOutput.setMuted(!wasMuted, of: device) else { return false }
            osd.show(wasMuted ? .volume : .muted, level: level, screenName: name, on: screen)
        } else {
            let step = fine ? 1 : VolumeStep.output.percent()
            let value = min(100, max(0, level + (key == .volumeUp ? step : -step)))
            guard AudioOutput.setVolume(Float(value) / 100, of: device) else { return false }
            volumeMemory.remember(value, of: device, reported: AudioOutput.volume(of: device) ?? volume)
            if wasMuted == true { _ = AudioOutput.setMuted(false, of: device) }
            osd.show(.volume, level: value, screenName: name, on: screen)
            playVolumeSound()
        }
        return true
    }

    /// A monitor's own speakers, which macOS can't change: sent to the monitor, shown on it.
    private func changeMonitorVolume(_ key: MediaKeys.Key, fine: Bool) -> Bool {
        guard let display = monitorPlayingSound(), let screen = screen(of: display) else { return false }
        let name = controller.name(of: display)
        if key == .mute {
            let muted = controls.toggleMute(display)
            osd.show(muted ? .muted : .volume, level: controls.volume(of: display), screenName: name, on: screen)
        } else {
            let step = fine ? 1 : VolumeStep.monitor.percent()
            let value = controls.adjustVolume(display, by: key == .volumeUp ? step : -step)
            osd.show(.volume, level: value, screenName: name, on: screen)
            playVolumeSound()
        }
        return true
    }

    /// Hush takes the volume keys, so macOS no longer plays its sound; play it here instead.
    private func playVolumeSound() {
        guard UserDefaults.standard.bool(forKey: Self.volumeSoundKey), let sound = volumeSound else { return }
        sound.stop()
        sound.play()
    }

    private func screen(of display: DisplayInfo) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.displayID
        }
    }

    // MARK: - Menu bar

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            toggleLastSwitched()
            return
        }
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let offCount = controller.displays().filter { !$0.isActive }.count
        if offCount == 0 { wakeAllPanel.close() } // nothing left to ask about
        button.image = MenuBarGlyph.image(asleep: offCount > 0)
        button.setAccessibilityLabel(offCount == 0 ? "Hush, all screens on" : "Hush, \(offCount) off")
        let showLabel = UserDefaults.standard.bool(forKey: Self.showLabelKey)
        button.title = showLabel && offCount > 0 ? " \(offCount) off" : ""
        button.imagePosition = .imageLeading
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let displays = controller.displays()

        let header = NSMenuItem()
        header.view = MenuItemHost(height: 62, clickable: false, content: self.header(displays))
        menu.addItem(header)
        menu.addItem(.separator())

        for display in displays {
            let item = NSMenuItem(title: controller.name(of: display), action: #selector(toggleFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = display.key
            let detail = display.isActive ? (display.isPrimary ? "On · primary" : "On") : "Napping"
            let row = DisplayRow(name: controller.name(of: display), detail: detail, isOn: display.isActive,
                                 portrait: display.bounds.height > display.bounds.width)
            item.view = MenuItemHost(height: 40, clickable: true, content: row)
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let allOn = NSMenuItem(title: "Wake All Screens…", action: #selector(askToWakeAll), keyEquivalent: "")
        allOn.target = self
        allOn.isEnabled = displays.contains { !$0.isActive }
        menu.addItem(allOn)
        menu.addItem(.separator())
        if let release = Updater.shared.available {
            menu.addItem(withTitle: "Update to Hush \(release.version)…", action: #selector(openUpdate), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
    }

    private func header(_ displays: [DisplayInfo]) -> MenuHeader {
        if let errorMessage {
            return MenuHeader(mood: .worried, title: errorMessage, subtitle: errorDetail, warning: true)
        }
        let off = displays.filter { !$0.isActive }

        let awake = displays.filter(\.isActive)
        switch off.count {
        case 0:
            return MenuHeader(mood: .awake, title: "All screens on", subtitle: "Click a screen to turn it off.")
        case 1:
            let primary = awake.first(where: \.isPrimary).map { controller.name(of: $0) } ?? "the other screen"
            return MenuHeader(mood: .asleep, title: "\(controller.name(of: off[0])) is napping",
                              subtitle: "Everything is on \(primary).")
        default:
            return MenuHeader(mood: .asleep, title: "\(off.count) screens napping", subtitle: "Click one to turn it back on.")
        }
    }

    /// What option-click toggles: the last display switched, else the primary
    /// display (unless it is the fallback), else the first display that isn't the fallback.
    private func optionClickTarget(in displays: [DisplayInfo]) -> DisplayInfo? {
        if let last = displays.first(where: { $0.key == controller.lastSwitchedKey }) { return last }
        let candidates = displays.filter { $0.key != controller.fallbackKey }
        return candidates.first(where: \.isPrimary) ?? candidates.first
    }

    // MARK: - Actions

    private enum Action {
        case off(String), on(String), allOn
    }

    @objc private func toggleFromMenu(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        toggle(key)
    }

    @objc private func askToWakeAll() {
        let off = controller.displays().filter { !$0.isActive }.map { controller.name(of: $0) }
        guard !off.isEmpty else { return }
        wakeAllPanel.askToWakeAll(names: off) { [weak self] in self?.wakeAll() }
    }

    /// Waits its turn if another switch is running, so a confirmed wake is never lost.
    private func wakeAll() {
        guard !busy else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.wakeAll() }
            return
        }
        run(.allOn)
    }

    private func toggleLastSwitched() {
        guard let target = optionClickTarget(in: controller.displays()) else { return }
        toggle(target.key)
    }

    private func toggle(_ key: String) {
        guard let display = controller.display(key) else { return }
        run(display.isActive ? .off(key) : .on(key))
    }

    private func run(_ action: Action) {
        guard !busy else { return }
        switch action {
        case .off:
            // One question at a time: the open one must be answered, or time out, first.
            if let key = unanswered {
                let name = controller.display(key).map { controller.name(of: $0) } ?? "the other screen"
                showError("Keep \(name) off?", detail: "Answer that first, then turn off another screen.")
                return
            }
        case .on(let key):
            if key == unanswered { closeQuestion() }
        case .allOn:
            closeQuestion()
        }
        busy = true
        Task { @MainActor in
            defer {
                busy = false
                updateIcon()
                rescue(after: 2)
            }
            do {
                switch action {
                case .off(let key):
                    try controller.turnOff(key)
                    unanswered = key
                    // macOS turns a portrait screen to landscape when the main goes off; turn it back.
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    controller.enforceOrientationLocks()
                    try? await Task.sleep(nanoseconds: 700_000_000) // let the screens settle first
                    ask(about: key)
                case .on(let key):
                    try await controller.turnOn(key)
                case .allOn:
                    try await controller.turnAllOn()
                }
                showError(nil)
            } catch HushError.lastDisplay {
                showError(HushError.lastDisplay.localizedDescription, detail: "You'd have nothing left to see.")
            } catch {
                showError(error.localizedDescription)
            }
        }
    }

    /// Only turning off can leave you stranded, so only that asks to be kept.
    private func ask(about key: String) {
        guard let display = controller.display(key), !display.isActive else {
            unanswered = nil
            return
        }
        revertPanel.show(napped: controller.name(of: display), awayFrom: display.displayID,
                         keep: { [weak self] in self?.unanswered = nil },
                         revert: { [weak self] in self?.wakeUnanswered(key) })
    }

    /// No answer, or "Turn It Back On". Waits its turn if another switch is running, so it's never lost.
    private func wakeUnanswered(_ key: String) {
        guard unanswered == key else { return }
        guard !busy else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.wakeUnanswered(key) }
            return
        }
        run(.on(key))
    }

    private func closeQuestion() {
        unanswered = nil
        revertPanel.close()
    }

    /// Wakes the napping screens when the last monitor that was on is gone (unplugged, lid closed).
    /// Waits first, since monitors drop out for a moment on their own, and keeps trying until one is on.
    private func rescue(after seconds: Double) {
        rescueCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self, !self.busy, self.controller.isStranded else { return }
            self.closeQuestion()
            self.busy = true
            Task { @MainActor in
                try? await self.controller.turnAllOn()
                self.busy = false
                self.updateIcon()
                self.rescue(after: 10)
            }
        }
        rescueCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: check)
    }

    private func showError(_ message: String?, detail: String = "Choose Wake All Screens to try again.") {
        errorMessage = message
        errorDetail = detail
        errorClear?.cancel()
        guard message != nil else { return }
        let clear = DispatchWorkItem { [weak self] in self?.errorMessage = nil }
        errorClear = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: clear)
        NSSound.beep()
    }

    @objc private func screensChanged() {
        updateIcon()
        DDC.forgetConnections()
        rescue(after: 3)
        // Catch rotations macOS makes on its own (wake, reconnect). Skipped mid-switch: run() does it.
        settleCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self, !self.busy else { return }
            self.controller.finishLateWakes()
            self.controller.enforceOrientationLocks()
            self.updateIcon()
        }
        settleCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: check)
    }

    @objc private func didWake() {
        reapply(after: 3)
        rescue(after: 5)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.mediaKeys.ensureRunning() }
    }

    /// macOS may switch a display back on after sleep or a restart; keep it the way the user left it.
    private func reapply(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, !self.busy else { return }
            do { try self.controller.reapplyDesiredState() } catch { self.showError(error.localizedDescription) }
            self.updateIcon()
        }
    }

    // MARK: - Windows

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(controller: controller, volume: volumePad)))
            window.title = "Hush Settings"
            window.styleMask = [.titled, .closable]
            window.setContentSize(NSSize(width: 600, height: 700))
            window.isReleasedWhenClosed = false
            settingsWindow = window
        }
        settingsWindow?.center()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Opens Settings, where the update shows its progress, and starts it.
    @MainActor @objc private func openUpdate() {
        openSettings()
        if Updater.shared.offersInstall { Task { await Updater.shared.install() } }
    }
}
