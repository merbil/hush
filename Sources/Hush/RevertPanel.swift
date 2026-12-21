import AppKit
import SwiftUI

/// Asks on the screen that stayed on whether the nap was right, with a countdown like macOS after
/// a resolution change. No answer wakes the screen again, so a wrong click never strands you.
final class RevertPanel {
    private var panel: NSPanel?
    private var timer: Timer?

    func show(seconds: Int = 10, napped name: String, awayFrom nappedID: CGDirectDisplayID,
              keep: @escaping () -> Void, revert: @escaping () -> Void) {
        close()
        let model = Countdown(remaining: seconds, name: name, total: seconds)
        let finish: (Bool) -> Void = { [weak self] kept in
            self?.close()
            kept ? keep() : revert()
        }
        let view = RevertView(model: model, keep: { finish(true) }, revert: { finish(false) })

        let panel = Self.makePanel(view, on: Self.screen(awayFrom: nappedID))
        self.panel = panel

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            model.remaining -= 1
            if model.remaining <= 0 { finish(false) }
        }
    }

    /// Asks before waking everything, on the screen in use. Waits for an answer; nothing is at risk.
    func askToWakeAll(names: [String], wake: @escaping () -> Void) {
        close()
        let view = WakeAllView(names: names, wake: { [weak self] in
            self?.close()
            wake()
        }, cancel: { [weak self] in self?.close() })
        let pointer = NSEvent.mouseLocation
        panel = Self.makePanel(view, on: NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main)
    }

    private static func makePanel(_ view: some View, on screen: NSScreen?) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 150),
                            styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.title = "Hush"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: view)
        if let screen {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - 180, y: frame.midY - 75))
        }
        panel.makeKeyAndOrderFront(nil) // key, so Return keeps and Escape wakes
        panel.orderFrontRegardless()
        return panel
    }

    /// The primary screen unless it is the one just napped, else any other screen.
    private static func screen(awayFrom id: CGDirectDisplayID) -> NSScreen? {
        let others = NSScreen.screens.filter {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value != id
        }
        return others.first
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel?.close()
        panel = nil
    }
}

final class Countdown: ObservableObject {
    @Published var remaining: Int
    let total: Int
    let name: String
    init(remaining: Int, name: String, total: Int = 10) {
        self.remaining = remaining
        self.total = total
        self.name = name
    }
}

struct RevertView: View {
    @ObservedObject var model: Countdown
    let keep: () -> Void
    let revert: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                ZStack(alignment: .bottomTrailing) {
                    Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: CGFloat(model.remaining) / CGFloat(max(model.total, 1)))
                        .stroke(HushPalette.moon, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 1), value: model.remaining)
                    HushFace(mood: .checking).padding(11)
                    Text("\(model.remaining)")
                        .font(.system(size: 12, weight: .bold)).monospacedDigit()
                        .foregroundStyle(HushPalette.ink)
                        .padding(.horizontal, 7).padding(.vertical, 1)
                        .background(Capsule().fill(HushPalette.moon))
                        .offset(x: 4, y: 4)
                }
                .frame(width: 76, height: 76)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Keep \(model.name) off?").font(.system(size: 14, weight: .semibold))
                    Text("Turning it back on in \(model.remaining) seconds if you don't answer.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button("Turn It Back On", action: revert).keyboardShortcut(.cancelAction)
                Button("Keep Off", action: keep).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 16)
        .frame(width: 360)
        .accessibilityElement(children: .contain)
    }
}

struct WakeAllView: View {
    let names: [String]
    let wake: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                HushFace(mood: .asleep).frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Wake all screens?").font(.system(size: 14, weight: .semibold))
                    Text("\(names.formatted(.list(type: .and))) will turn back on.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Wake All", action: wake).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 16)
        .frame(width: 360)
        .accessibilityElement(children: .contain)
    }
}
