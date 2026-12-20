import AppKit
import SwiftUI

let menuWidth: CGFloat = 300

/// Hosts a SwiftUI view inside an NSMenuItem. Clickable rows draw the menu's hover highlight
/// themselves (a soft fill, so the text keeps its color) and run their item's action on click.
/// Return on a highlighted row runs the same action through the menu.
final class MenuItemHost<Content: View>: NSView {
    private let clickable: Bool

    init(height: CGFloat, clickable: Bool, content: Content) {
        self.clickable = clickable
        super.init(frame: NSRect(x: 0, y: 0, width: menuWidth, height: height))
        let hosting = NSHostingView(rootView: content)
        hosting.frame = bounds
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        clickable && frame.contains(point) ? self : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard clickable, enclosingMenuItem?.isHighlighted == true else { return }
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 5, yRadius: 5).fill()
    }

    override func mouseUp(with event: NSEvent) {
        guard clickable, let item = enclosingMenuItem, let action = item.action else { return }
        item.menu?.cancelTracking()
        NSApp.sendAction(action, to: item.target, from: item)
    }
}

struct MenuHeader: View {
    let mood: FaceMood
    let title: String
    let subtitle: String
    var warning = false

    var body: some View {
        HStack(spacing: 12) {
            HushFace(mood: mood).frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Text(subtitle).font(.system(size: 11))
                    .foregroundStyle(warning ? Color.red : Color.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(width: menuWidth, height: 62)
        .accessibilityElement(children: .combine)
    }
}

struct DisplayRow: View {
    let name: String
    let detail: String
    let isOn: Bool
    var portrait = false

    var body: some View {
        HStack(spacing: 10) {
            HushFace(mood: isOn ? .awake : .asleep, portrait: portrait).frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 13))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            MenuSwitch(isOn: isOn)
        }
        .padding(.horizontal, 14)
        .frame(width: menuWidth, height: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(isOn ? "on" : "off")")
        .accessibilityAddTraits(.isButton)
    }
}

/// Drawn instead of a system switch: macOS greys system switches out inside menus, so on and
/// off looked the same.
struct MenuSwitch: View {
    let isOn: Bool

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(isOn ? Color(red: 0.204, green: 0.780, blue: 0.349) : Color.secondary.opacity(0.3))
            Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5).padding(2)
        }
        .frame(width: 30, height: 18)
        .accessibilityHidden(true)
    }
}
