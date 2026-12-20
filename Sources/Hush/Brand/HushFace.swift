import AppKit
import SwiftUI

/// Hush's colors: dark navy, warm grey-white, one amber accent. Fixed, the same in light and dark.
enum HushPalette {
    static let ink = Color(red: 0.082, green: 0.090, blue: 0.169)      // #15172b
    static let night = Color(red: 0.149, green: 0.165, blue: 0.290)    // #262a4a
    static let dusk = Color(red: 0.227, green: 0.247, blue: 0.400)     // #3a3f66
    static let eye = Color(red: 0.925, green: 0.922, blue: 0.902)      // #ecebe6
    static let moon = Color(red: 0.910, green: 0.710, blue: 0.290)     // #e8b54a
}

enum FaceMood {
    case awake      // every screen on
    case checking   // glancing at the other screen while asking to keep the nap
    case asleep     // a screen is off
    case worried    // refused or failed
}

/// The character: a plain monitor whose screen shows two eyes. Drawn on a 120 × 120 grid.
/// `portrait` draws a tall monitor, so a vertical screen is recognisable in menus and Settings.
struct HushFace: View {
    var mood: FaceMood
    var portrait = false

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 120
            context.translateBy(x: (size.width - 120 * scale) / 2, y: (size.height - 120 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let screen = mood == .asleep ? HushPalette.ink : HushPalette.night
            let bodyRect = portrait ? CGRect(x: 32, y: 6, width: 56, height: 84) : CGRect(x: 12, y: 24, width: 96, height: 66)
            let screenRect = bodyRect.insetBy(dx: 5, dy: 5)
            let spread: CGFloat = portrait ? 10 : 14.5          // eye centers sit this far either side
            let midY = screenRect.midY - 2
            let lineWidth: CGFloat = portrait ? 11 : 15

            var stand = Path()
            stand.addLines([CGPoint(x: 54, y: 88), CGPoint(x: 66, y: 88), CGPoint(x: 68, y: 99), CGPoint(x: 52, y: 99)])
            stand.closeSubpath()
            let base = Path(roundedRect: CGRect(x: 38, y: 98, width: 44, height: 5), cornerRadius: 2.5)
            let body = Path(roundedRect: bodyRect, cornerRadius: 9)
            let edge = GraphicsContext.Shading.color(HushPalette.eye.opacity(0.28)) // keeps the dark body visible on dark menus
            for part in [stand, base, body] { context.stroke(part, with: edge, lineWidth: 2.5) }
            for part in [stand, base, body] { context.fill(part, with: .color(HushPalette.ink)) }
            context.fill(Path(roundedRect: screenRect, cornerRadius: 5), with: .color(screen))

            func eyes(shift: CGFloat = 0, centerY: CGFloat, height: CGFloat) {
                for side in [-spread, spread] {
                    let rect = CGRect(x: 60 + side + shift - 3.5, y: centerY - height / 2, width: 7, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 3.5), with: .color(HushPalette.eye))
                }
            }
            func line(_ rect: CGRect) {
                context.fill(Path(roundedRect: rect, cornerRadius: rect.height / 2), with: .color(HushPalette.eye.opacity(0.8)))
            }

            switch mood {
            case .awake:
                eyes(centerY: midY, height: 16)
            case .checking:
                eyes(shift: portrait ? 5 : 8, centerY: midY + 1, height: 13)
            case .asleep:
                for side in [-spread, spread] {
                    line(CGRect(x: 60 + side - lineWidth / 2, y: midY, width: lineWidth, height: 3.5))
                }
                let moon = CGRect(x: screenRect.maxX - 17, y: screenRect.minY + 4, width: 14, height: 14)
                context.fill(Path(ellipseIn: moon), with: .color(HushPalette.moon))
                context.fill(Path(ellipseIn: CGRect(x: moon.minX + 4, y: moon.minY - 3, width: 12, height: 12)), with: .color(screen))
            case .worried:
                eyes(centerY: midY + 2, height: 12)
                line(CGRect(x: 60 - (portrait ? 6 : 8), y: midY + 15, width: portrait ? 12 : 16, height: 2.6))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The menu bar glyph: the same face in one color, as a template image so it follows the menu bar.
/// Open eyes when every screen is on, closed eyes and a small moon when one is off.
enum MenuBarGlyph {
    static func image(asleep: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            NSColor.black.set()
            let body = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 3.5, width: 14, height: 10), xRadius: 2.6, yRadius: 2.6)
            body.lineWidth = 1.5
            body.stroke()
            let stand = NSBezierPath()
            stand.move(to: NSPoint(x: 8.5, y: 13.5)); stand.line(to: NSPoint(x: 8.5, y: 16.3))
            stand.move(to: NSPoint(x: 6.3, y: 16.3)); stand.line(to: NSPoint(x: 10.7, y: 16.3))
            stand.lineWidth = 1.5
            stand.lineCapStyle = .round
            stand.stroke()
            if asleep {
                let lids = NSBezierPath()
                lids.move(to: NSPoint(x: 4.8, y: 8.8)); lids.line(to: NSPoint(x: 7.4, y: 8.8))
                lids.move(to: NSPoint(x: 9.6, y: 8.8)); lids.line(to: NSPoint(x: 12.2, y: 8.8))
                lids.lineWidth = 1.4
                lids.lineCapStyle = .round
                lids.stroke()
                NSBezierPath(ovalIn: NSRect(x: 15.2, y: 0.3, width: 4.4, height: 4.4)).fill()
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: NSRect(x: 16.7, y: -0.6, width: 3.8, height: 3.8)).fill()
            } else {
                NSBezierPath(roundedRect: NSRect(x: 5.6, y: 6.6, width: 1.8, height: 4), xRadius: 0.9, yRadius: 0.9).fill()
                NSBezierPath(roundedRect: NSRect(x: 9.6, y: 6.6, width: 1.8, height: 4), xRadius: 0.9, yRadius: 0.9).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// The app icon: Hush asleep against a night sky, on the macOS icon grid (824 pt squircle in 1024).
struct AppIconView: View {
    private let stars: [(CGFloat, CGFloat, CGFloat)] = [
        (0.20, 0.22, 7), (0.78, 0.18, 5), (0.30, 0.78, 5), (0.84, 0.66, 6), (0.52, 0.12, 4), (0.68, 0.84, 4),
    ]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [HushPalette.dusk, HushPalette.night, HushPalette.ink],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            GeometryReader { geo in
                ForEach(stars.indices, id: \.self) { i in
                    Circle().fill(HushPalette.eye.opacity(0.7))
                        .frame(width: stars[i].2, height: stars[i].2)
                        .position(x: geo.size.width * stars[i].0, y: geo.size.height * stars[i].1)
                }
            }
            HushFace(mood: .asleep)
                .padding(90)
                .background(Circle().fill(HushPalette.eye.opacity(0.06)).padding(110))
        }
        .frame(width: 824, height: 824)
        .shadow(color: .black.opacity(0.3), radius: 18, y: 10)
        .frame(width: 1024, height: 1024)
    }
}
