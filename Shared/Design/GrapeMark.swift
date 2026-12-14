import SwiftUI

/// The Dionysus mark: a flat grape cluster, a stem and two leaves, one colour.
struct GrapeMark: View {
    var color: Color = Theme.grape
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 64
            func c(_ x: CGFloat, _ y: CGFloat) { ctx.fill(Path(ellipseIn: CGRect(x: (x - 6.6) * s, y: (y - 6.6) * s, width: 13.2 * s, height: 13.2 * s)), with: .color(color)) }
            ctx.fill(Path(roundedRect: CGRect(x: 30.6 * s, y: 6 * s, width: 2.8 * s, height: 16 * s), cornerRadius: 1.4 * s), with: .color(color))
            var l = Path(); l.move(to: CGPoint(x: 32 * s, y: 17 * s))
            l.addCurve(to: CGPoint(x: 17 * s, y: 9 * s), control1: CGPoint(x: 30 * s, y: 10 * s), control2: CGPoint(x: 23 * s, y: 7 * s))
            l.addCurve(to: CGPoint(x: 32 * s, y: 17 * s), control1: CGPoint(x: 19 * s, y: 16 * s), control2: CGPoint(x: 26 * s, y: 19 * s))
            var r = Path(); r.move(to: CGPoint(x: 32 * s, y: 17 * s))
            r.addCurve(to: CGPoint(x: 47 * s, y: 9 * s), control1: CGPoint(x: 34 * s, y: 10 * s), control2: CGPoint(x: 41 * s, y: 7 * s))
            r.addCurve(to: CGPoint(x: 32 * s, y: 17 * s), control1: CGPoint(x: 45 * s, y: 16 * s), control2: CGPoint(x: 38 * s, y: 19 * s))
            ctx.fill(l, with: .color(color)); ctx.fill(r, with: .color(color))
            c(20, 29); c(32, 29); c(44, 29); c(26, 41); c(38, 41); c(32, 53)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("Dionysus")
    }
}
