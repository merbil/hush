import AppKit
import HushCore
import SwiftUI

/// `Hush --snapshots <folder>` renders the app's windows to PNGs in light and dark, for design
/// review without touching the displays. The menu is drawn by MenuMock, since a real NSMenu
/// can't be captured offscreen.
enum Snapshots {
    static func run(into folder: String) {
        let controller = DisplayController(defaults: .standard)
        let url = URL(fileURLWithPath: folder)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let main = "LG ULTRAFINE", vertical = "LG FULL HD"
        let level = OSD.Model()
        level.level = 30
        level.screenName = "External Headphones"
        let volume = VolumePad(model: level, refresh: { true }, press: { _ in })

        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let shots: [(String, AnyView)] = [
                ("menu-all-on", AnyView(MenuMock(header: MenuHeader(mood: .awake, title: "All screens on", subtitle: "Click a screen to turn it off."),
                                                 rows: [DisplayRow(name: main, detail: "On · primary", isOn: true),
                                                        DisplayRow(name: vertical, detail: "On", isOn: true, portrait: true)],
                                                 allOnEnabled: false))),
                ("menu-main-off", AnyView(MenuMock(header: MenuHeader(mood: .asleep, title: "\(main) is napping", subtitle: "Everything is on \(vertical)."),
                                                   rows: [DisplayRow(name: main, detail: "Napping", isOn: false),
                                                          DisplayRow(name: vertical, detail: "On · primary", isOn: true, portrait: true)],
                                                   allOnEnabled: true))),
                ("menu-refused", AnyView(MenuMock(header: MenuHeader(mood: .worried, title: "Can't turn off the last screen",
                                                                     subtitle: "You'd have nothing left to see.", warning: true),
                                                  rows: [DisplayRow(name: main, detail: "Napping", isOn: false),
                                                         DisplayRow(name: vertical, detail: "On · primary", isOn: true, portrait: true)],
                                                  allOnEnabled: true))),
                ("menubar-icons", AnyView(MenuBarMock())),
                ("osd-volume", AnyView(OSDView(model: { let m = OSD.Model(); m.level = 62; m.screenName = main; return m }()))),
                ("revert-panel", AnyView(RevertView(model: Countdown(remaining: 7, name: main), keep: {}, revert: {}))),
                ("wake-all-panel", AnyView(WakeAllView(names: [main], wake: {}, cancel: {}))),
                ("settings-general", AnyView(SettingsView(controller: controller, volume: volume, tab: 0))),
                ("settings-displays", AnyView(SettingsView(controller: controller, volume: volume, tab: 1))),
                ("settings-about", AnyView(SettingsView(controller: controller, volume: volume, tab: 2))),
            ]
            for (name, view) in shots {
                render(view, appearance: appearance, to: url.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }
    }

    /// `Hush --icon <file.png>`: the 1024 px app icon, for scripts/make-icon.sh.
    @MainActor static func icon(to path: String) {
        let renderer = ImageRenderer(content: AppIconView())
        renderer.scale = 1
        guard let image = renderer.cgImage else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private static func render(_ view: AnyView, appearance: NSAppearance.Name, to file: URL) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.appearance = NSAppearance(named: appearance)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3)) // let onAppear fill in data
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
    }
}

/// The menu as menuNeedsUpdate builds it: the real header and rows, plus drawn standard items.
private struct MenuMock: View {
    let header: MenuHeader
    let rows: [DisplayRow]
    let allOnEnabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            divider
            ForEach(rows.indices, id: \.self) { rows[$0] }
            divider
            item("Wake All Screens…", enabled: allOnEnabled)
            divider
            item("Settings…", shortcut: "⌘,")
        }
        .padding(.vertical, 5)
        .frame(width: menuWidth)
        .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.15)))
        .padding(24)
    }

    private var divider: some View {
        Divider().padding(.horizontal, 14).padding(.vertical, 5)
    }

    private func item(_ title: String, shortcut: String? = nil, enabled: Bool = true) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let shortcut { Text(shortcut).foregroundStyle(.secondary) }
        }
        .font(.system(size: 13))
        .foregroundStyle(enabled ? Color.primary : Color.secondary)
        .padding(.horizontal, 14).frame(height: 22)
    }
}

/// The menu bar glyph in its three looks: all on, one off, one off with the optional label.
private struct MenuBarMock: View {
    var body: some View {
        HStack(spacing: 28) {
            cell(asleep: false, label: nil, caption: "All on")
            cell(asleep: true, label: nil, caption: "One off")
            cell(asleep: true, label: "1 off", caption: "One off, label on")
        }
        .padding(24)
    }

    private func cell(asleep: Bool, label: String?, caption: String) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(nsImage: MenuBarGlyph.image(asleep: asleep)).renderingMode(.template)
                if let label { Text(label).font(.system(size: 13)) }
            }
            .padding(.horizontal, 10).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
    }
}
