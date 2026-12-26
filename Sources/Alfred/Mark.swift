import AppKit
import SwiftUI

/// What Alfred wears: black, ivory linen and one metal, a pale gold. No other colour, few parts, thin lines.
enum Livery {
    static let ink = Color(red: 0.05, green: 0.049, blue: 0.052)
    static let ivory = Color(red: 0.95, green: 0.93, blue: 0.88)
    static let gold = Color(red: 0.80, green: 0.69, blue: 0.51)
    static let claret = Color(red: 0.80, green: 0.47, blue: 0.43)
    static let metal = LinearGradient(colors: [Color(red: 0.93, green: 0.86, blue: 0.72), gold, Color(red: 0.52, green: 0.43, blue: 0.29)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let linen = LinearGradient(colors: [Color(red: 0.98, green: 0.965, blue: 0.93), Color(red: 0.85, green: 0.82, blue: 0.76)], startPoint: .top, endPoint: .bottom)
}

struct BowTie: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for m in [false, true] {
            func q(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + r.width * (m ? 1 - x : x), y: r.minY + r.height * y) }
            p.move(to: q(0.455, 0.4))
            p.addCurve(to: q(0.03, 0.03), control1: q(0.33, 0.33), control2: q(0.16, 0.08))
            p.addQuadCurve(to: q(0, 0.08), control: q(0, 0.01))
            p.addQuadCurve(to: q(0, 0.92), control: q(0.045, 0.5))
            p.addQuadCurve(to: q(0.03, 0.97), control: q(0, 0.99))
            p.addCurve(to: q(0.455, 0.6), control1: q(0.16, 0.92), control2: q(0.33, 0.67))
            p.closeSubpath()
        }
        p.addRoundedRect(in: CGRect(x: r.minX + r.width * 0.468, y: r.minY + r.height * 0.33, width: r.width * 0.064, height: r.height * 0.34), cornerSize: CGSize(width: r.width * 0.018, height: r.width * 0.018))
        return p
    }
}

/// Alfred at rest: a bow tie in the ring of a monocle. The app icon, the menu bar and the dozing pill share it.
struct Emblem: View {
    /// Against its width.
    var line = 0.032
    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            ZStack {
                Circle().strokeBorder(Livery.metal, lineWidth: d * line)
                BowTie().fill(Livery.linen).frame(width: d * 0.54, height: d * 0.246)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// Alfred attending to you: the same ring, with an ivory eye in it.
struct Eye: View {
    /// Where it looks, -1...1.
    var look = CGSize.zero
    /// How wide it is open: 1 at rest.
    var size = 1.0
    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height), e = d * 0.4 * size
            ZStack {
                Circle().strokeBorder(Livery.metal, lineWidth: d * 0.05)
                ZStack {
                    Circle().fill(Livery.linen)
                    Circle().fill(Livery.ink).frame(width: e * 0.26, height: e * 0.26).offset(x: e * 0.17, y: -e * 0.17)
                }
                .frame(width: e, height: e)
                .offset(x: look.width * d * 0.15, y: look.height * d * 0.15)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// 1024 x 1024, with the margins macOS expects. `line` is the thickness of the ring: small icons need a stronger one.
struct AppIcon: View {
    var line = 0.029
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 186, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [Color(red: 0.105, green: 0.103, blue: 0.105), Color(red: 0.035, green: 0.034, blue: 0.036)], startPoint: .top, endPoint: .bottom))
            Emblem(line: line).frame(width: line > 0.04 ? 540 : 452, height: line > 0.04 ? 540 : 452)
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 3)
        }
        .frame(width: 824, height: 824)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.35), radius: 18, y: 12)
        .frame(width: 1024, height: 1024)
    }
}

enum MenuIcon {
    /// Drawn in black; macOS recolours it for light and dark menu bars.
    static func image(paused: Bool, problem: Bool) -> NSImage {
        let image = NSImage(size: CGSize(width: 20, height: 16), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.setAlpha(paused ? 0.45 : 1)
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            c.setLineWidth(1.2)
            c.strokeEllipse(in: CGRect(x: 2.8, y: 0.8, width: 14.4, height: 14.4))
            c.addPath(BowTie().path(in: CGRect(x: 5.6, y: 5.9, width: 8.8, height: 4.2)).cgPath)
            c.fillPath()
            if problem {
                c.setBlendMode(.clear)
                c.fillEllipse(in: CGRect(x: 13, y: 8.6, width: 7.4, height: 7.4))
                c.setBlendMode(.normal)
                c.fillEllipse(in: CGRect(x: 14.4, y: 10, width: 4.6, height: 4.6))
            }
            c.endTransparencyLayer()
            return true
        }
        image.isTemplate = true
        return image
    }
}
