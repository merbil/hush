import AppKit
import SwiftUI

/// The volume box near the bottom of the screen being changed: a ring that fills
/// to the level with the number inside, like the Dial app's volume box, in Hush's colors.
final class OSD {
    enum Kind {
        case volume, muted

        var symbol: String {
            switch self {
            case .volume: return "speaker.wave.2.fill"
            case .muted: return "speaker.slash.fill"
            }
        }

        var title: String {
            switch self {
            case .volume: return "Volume"
            case .muted: return "Muted"
            }
        }
    }

    private var panel: NSPanel?
    /// Also drawn in Settings, so the box there follows the keys.
    let model = Model()
    private var hide: DispatchWorkItem?
    /// Bumped on every show, so a fade that started earlier can't hide the new level.
    private var generation = 0
    static let size: CGFloat = 176

    func show(_ kind: Kind, level: Int, screenName: String, on screen: NSScreen) {
        model.kind = kind
        model.level = level
        model.screenName = screenName
        generation += 1
        let gen = generation

        let panel = self.panel ?? makePanel()
        let frame = screen.visibleFrame
        panel.setFrame(NSRect(x: (frame.midX - Self.size / 2).rounded(), y: frame.minY + 110,
                              width: Self.size, height: Self.size), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        hide?.cancel()
        let work = DispatchWorkItem { [weak self, weak panel] in
            guard let self, let panel, gen == self.generation else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; panel.animator().alphaValue = 0 }) { [weak self] in
                guard let self, gen == self.generation else { return }
                panel.orderOut(nil)
            }
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.size, height: Self.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: OSDView(model: model))
        self.panel = panel
        return panel
    }

    final class Model: ObservableObject {
        @Published var kind: Kind = .volume
        @Published var level = 0
        @Published var screenName = ""
    }
}

struct OSDView: View {
    @ObservedObject var model: OSD.Model

    var body: some View {
        VStack(spacing: 9) {
            ZStack {
                Circle().stroke(HushPalette.eye.opacity(0.12), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: model.kind == .muted ? 0 : CGFloat(model.level) / 100)
                    .stroke(HushPalette.moon, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.2, dampingFraction: 0.8), value: model.level)
                if model.kind == .muted {
                    Image(systemName: model.kind.symbol).font(.system(size: 26, weight: .medium))
                        .foregroundStyle(HushPalette.eye)
                } else {
                    Text("\(model.level)")
                        .font(.system(size: 26, weight: .medium, design: .rounded)).monospacedDigit()
                        .foregroundStyle(HushPalette.eye)
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.12), value: model.level)
                }
            }
            .frame(width: 84, height: 84)
            VStack(spacing: 2) {
                Label(model.kind.title, systemImage: model.kind.symbol)
                    .font(.system(size: 11, weight: .semibold)).textCase(.uppercase).tracking(0.6)
                    .foregroundStyle(HushPalette.eye.opacity(0.85))
                Text(model.screenName)
                    .font(.system(size: 10)).foregroundStyle(HushPalette.eye.opacity(0.5)).lineLimit(1)
            }
        }
        .frame(width: OSD.size, height: OSD.size)
        .background(RoundedRectangle(cornerRadius: 30, style: .continuous)
            .fill(LinearGradient(colors: [HushPalette.night, HushPalette.ink], startPoint: .top, endPoint: .bottom))
            .opacity(0.96))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(HushPalette.eye.opacity(0.1)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.kind == .muted ? "Muted" : "\(model.kind.title) \(model.level) percent")
    }
}
