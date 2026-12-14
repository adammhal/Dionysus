import SwiftUI

/// The mic as a living orb of wine. Idle it is the mic. Searching it draws in, its edge moves,
/// and a thread of lamp light runs round it. Found, the orb opens into the title's art.
struct Orb: View {
    let searching: Bool
    var listening = false
    /// The voice, 0 to 1, while listening: the edge moves with it and the lamp inside brightens.
    var level: Double = 0

    private var amount: Double { listening ? 0.7 + level * 2.4 : (searching ? 1 : 0) }

    var body: some View {
        TimelineView(.animation(paused: !searching && !listening)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            ZStack {
                Blob(phase: t, amount: amount)
                    .fill(RadialGradient(colors: [Color(red: 232 / 255, green: 112 / 255, blue: 150 / 255), Theme.wine, Color(red: 122 / 255, green: 22 / 255, blue: 54 / 255)],
                                         center: UnitPoint(x: 0.4, y: 0.28), startRadius: 2, endRadius: 62))
                    .overlay {
                        // lamp light inside, from above
                        Blob(phase: t, amount: amount)
                            .fill(RadialGradient(colors: [Theme.lamp.opacity(listening ? 0.2 + level * 0.45 : (searching ? 0.32 : 0.16)), .clear], center: UnitPoint(x: 0.5, y: 0.25), startRadius: 0, endRadius: 46))
                            .blendMode(.screen)
                    }
                    .overlay(Blob(phase: t, amount: amount).stroke(.white.opacity(0.16), lineWidth: 1))
                    .shadow(color: Theme.wine.opacity(0.5), radius: searching ? 16 : (listening ? 10 + level * 14 : 9))
                Image(systemName: "mic.fill").font(.system(size: 38, weight: .semibold)).foregroundStyle(.white)
                    .opacity(searching || listening ? 0 : 1).scaleEffect(searching || listening ? 0.6 : 1)
                // the thread of lamp light
                Circle().trim(from: 0, to: 0.2)
                    .stroke(Theme.lamp, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .frame(width: 128, height: 128)
                    .rotationEffect(.radians(t * 4.2))
                    .opacity(searching ? 0.95 : 0)
            }
            .scaleEffect(searching ? 0.68 : (listening ? 1.04 + level * 0.1 : 1))
        }
        .frame(width: 104, height: 104)
        .animation(.timingCurve(0.3, 0, 0.1, 1, duration: 0.5), value: searching)
        .animation(.timingCurve(0.3, 0, 0.1, 1, duration: 0.4), value: listening)
        .animation(.easeOut(duration: 0.12), value: level)
    }
}

/// A circle whose edge breathes in two slow waves.
struct Blob: Shape {
    var phase: Double
    var amount: Double
    var animatableData: Double { get { amount } set { amount = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY), base = min(r.width, r.height) / 2
        for i in 0...64 {
            let a = Double(i) / 64 * .pi * 2
            let d = 1 + amount * 0.07 * (sin(a * 3 + phase * 3.3) * 0.6 + sin(a * 5 - phase * 2.4) * 0.4)
            let pt = CGPoint(x: c.x + cos(a) * base * d, y: c.y + sin(a) * base * d)
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        p.closeSubpath()
        return p
    }
}

/// Found: the art grows out of the orb until it fills the screen.
struct OrbOpening: View {
    let item: MediaItem?
    var body: some View {
        GeometryReader { g in
            let full = hypot(g.size.width, g.size.height) + 20
            // the same treatment as the Sources backdrop, so the hand-over is one continuous image
            CachedImage(url: item.flatMap(WatchArt.backdrop)) { Color.black }
                .blur(radius: 6).brightness(-0.42).saturation(0.8).scaleEffect(1.15)
                .frame(width: g.size.width, height: g.size.height)
                .clipped()
                .clipShape(Circle().size(width: item == nil ? 70 : full, height: item == nil ? 70 : full)
                    .offset(x: (g.size.width - (item == nil ? 70 : full)) / 2, y: (g.size.height - (item == nil ? 70 : full)) / 2))
                .opacity(item == nil ? 0 : 1)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
