#if os(iOS) || os(tvOS)
import SwiftUI

// The living dot field, design language v1 section 2. Lifted from DesignLab/Sources/App.swift (120 fps on Goobert,
// 2026-12-12: about 2700 dots at 30 px, 2 sub-steps, 17 opacity buckets). Added: clearing under text once settled.

private let lamp = Theme.lamp

/// Where people are in the art (R28, Adam: "that's good"): a Vision person mask laid over the screen where the
/// backdrop sits. A dot is not drawn where the mask, widened by 3 px, is above .5.
struct PersonMask {
    let width: Int, height: Int
    let values: [UInt8]
    /// The mask's place on screen (the backdrop's drawn rect).
    let frame: CGRect
    func covers(_ x: Float, _ y: Float) -> Bool {
        let fx = Float(frame.minX), fy = Float(frame.minY), fw = Float(frame.width), fh = Float(frame.height)
        for (ox, oy) in [(0, 0), (3, 0), (-3, 0), (0, 3), (0, -3)] as [(Float, Float)] {
            let u = (x + ox - fx) / fw, v = (y + oy - fy) / fh
            guard u >= 0, u < 1, v >= 0, v < 1 else { continue }
            if values[Int(v * Float(height)) * width + Int(u * Float(width))] > 127 { return true }
        }
        return false
    }
}

/// The field: every dot a particle with a home, springs back, pushed by the focus (spec section 2).
final class DotField {
    /// People in the art: no dots on them.
    var mask: PersonMask?
    /// Flying through rows (Adam, 2026-12-13): the field holds still and dims, and one dot per row flies to the right
    /// edge as a rail, the current row's dot lit; when it settles they spring home.
    var rail: (count: Int, index: Int)?
    private var railK: Float = 0
    /// Text on screen: once the focus has settled, dots within 34 px fade out (quadratic), over about 0.4 s.
    var clear: [CGRect] = []
    var settled = false
    /// Grid spacing in points; nil is 30 at 1920 wide (the TV).
    var spacing: Float?
    /// Text clearing: on the TV dots quiet to 30% within 60 pt; on the phone they clear (floor 0) within 10 pt.
    var clearReach: Float = 60
    var clearFloor: Float = 0.3
    /// A finger on the glass (phone): dots within 60 pt are pushed away.
    var pointer: CGPoint?
    /// Quieter under this rect (the phone's artwork).
    var quiet: CGRect?
    /// How far the focused element pushes dots (70 on the TV, 34 on the phone).
    var reach: Float = 70
    private var clearFade: Float = 0
    struct Dot { var bx, by, x, y, vx, vy, ph: Float }
    private var dots: [Dot] = []
    /// Where every dot is right now, for a hand-off (the player's sphere is made of the page's own dots).
    func positions() -> [CGPoint] { dots.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) } }
    /// While handing off, the page's own dots fade out (the 420 in the sphere are theirs); coming home, the whole
    /// field fades back in while those 420 fly to their places.
    var gone = false
    private var presence: Double = 1
    private var last: Date?
    private var size: CGSize = .zero
    private var buckets = [Path](repeating: Path(), count: 17)
    /// v1.7 item 6: the art's colours, per dot, made safe (a few tones), crossfading over 0.52 s when they change.
    private var palette: FieldPalette?, prev: FieldPalette?
    private var fadeStart = Date.distantPast
    private var tonePaths: [Path] = [], prevPaths: [Path] = []
    func setPalette(_ p: FieldPalette?) {
        guard p?.cells != palette?.cells else { return }
        prev = palette; palette = p; fadeStart = Date()
    }
    private var radii: [Float] = []
    var fps: Double = 0
    var count: Int { dots.count }
    private var frameTimes: [Double] = []

    func build(_ s: CGSize) {
        size = s; dots = []
        let sp: Float = spacing ?? 30 * Float(s.width / 1920)
        var r = -1
        while Float(r) * sp * 0.87 < Float(s.height) + sp { var c = -1
            while Float(c) * sp < Float(s.width) + sp {
                let hx = Float(c) * sp + (r % 2 != 0 ? sp / 2 : 0), hy = Float(r) * sp * 0.87
                dots.append(Dot(bx: hx, by: hy, x: hx, y: hy, vx: 0, vy: 0, ph: (hx * 12.9898 + hy * 78.233).truncatingRemainder(dividingBy: 6.283)))
                c += 1 }
            r += 1 }
    }

    func step(to date: Date, focus: CGRect?) {
        let dt = Float(min(1.0 / 30, last.map { date.timeIntervalSince($0) } ?? 1.0 / 60)); last = date
        frameTimes.append(Double(dt)); if frameTimes.count > 30 { frameTimes.removeFirst() }
        fps = 1 / max(0.001, frameTimes.reduce(0, +) / Double(frameTimes.count))
        let t = Float(date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10000))
        let k: Float = 60, cd: Float = 2 * 0.5 * sqrtf(k), h = dt / 2, pr: Float = reach
        let F = focus.map { (Float($0.minX) - 6, Float($0.minY) - 6, Float($0.width) + 12, Float($0.height) + 12) }
        for i in buckets.indices { buckets[i] = Path() }
        let fade = Float(min(1, Date().timeIntervalSince(fadeStart) / 0.52))
        if fade >= 1 { prev = nil }
        if let p = palette { tonePaths = [Path](repeating: Path(), count: p.tones.count * 17) } else { tonePaths = [] }
        if let p = prev { prevPaths = [Path](repeating: Path(), count: p.tones.count * 17) } else { prevPaths = [] }
        let W = Float(size.width), Hh = Float(size.height)
        clearFade = settled ? min(1, clearFade + dt / 0.4) : max(0, clearFade - dt / 0.15)
        // only the quiet zones on screen (rows loaded off screen kept theirs in the list), so each dot checks a few
        let screen = CGRect(origin: .zero, size: size).insetBy(dx: -40, dy: -40)
        let C = clear.filter { $0.intersects(screen) }.map { (Float($0.minX), Float($0.minY), Float($0.maxX), Float($0.maxY)) }
        railK = rail != nil ? min(1, railK + dt / 0.22) : max(0, railK - dt / 0.35)
        let rc = rail?.count ?? lastRail.count, ri = rail?.index ?? lastRail.index
        if let r = rail { lastRail = r }
        let railH: Float = min(760, Float(rc) * 44), railTop = (Float(size.height) - railH) / 2
        let railStride = max(1, dots.count / max(1, rc))
        for i in dots.indices {
            var p = dots[i]
            var hx = p.bx + sinf(p.by * 0.011 + t * 0.5 + p.ph) * 2.2, hy = p.by + cosf(p.bx * 0.009 + t * 0.42 + p.ph) * 2.2
            // a rail dot: its home is its row's place on the right edge while flying
            let railRow = railK > 0 && rc > 1 && i % railStride == 0 ? i / railStride : -1
            if railRow >= 0, railRow < rc {
                hx = Float(size.width) - 58
                hy = railTop + railH * Float(railRow) / Float(rc - 1)
            } else if railK > 0.98 {
                // the rest of the field holds still (no physics while flying), dimmed
                dots[i] = p
                if b0(p, t) * 0.35 >= 0.045 { addDot(p, b0(p, t) * 0.35, 0, W, Hh) }
                continue
            }
            var near: Float = 0
            for _ in 0..<2 {
                var fx: Float = 0, fy: Float = 0
                if let (X, Y, W, H) = F {
                    let ex = max(X, min(p.x, X + W)), ey = max(Y, min(p.y, Y + H))
                    var dx = p.x - ex, dy = p.y - ey, d = sqrtf(dx * dx + dy * dy)
                    let inside = p.x > X && p.x < X + W && p.y > Y && p.y < Y + H
                    if inside || d < pr {
                        if inside || d < 0.1 { dx = p.x - (X + W / 2); dy = p.y - (Y + H / 2); d = max(1, sqrtf(dx * dx + dy * dy)) }
                        let f = 2600 * powf(min(1.6, 1 - (inside ? 0 : d) / pr), 2)
                        fx += dx / d * f; fy += dy / d * f
                    }
                    near = expf(-(inside ? 0 : d) / 160)
                }
                if let P = pointer {
                    let dx = p.x - Float(P.x), dy = p.y - Float(P.y), d = sqrtf(dx * dx + dy * dy)
                    if d < 60 && d > 0.1 { let f = 2200 * powf(1 - d / 60, 2); fx += dx / d * f; fy += dy / d * f }
                }
                p.vx += (-k * (p.x - hx) - cd * p.vx + fx) * h; p.vy += (-k * (p.y - hy) - cd * p.vy + fy) * h
                p.x += p.vx * h; p.y += p.vy * h
            }
            dots[i] = p
            if let (X, Y, W, H) = F, p.x > X + 6 && p.x < X + W - 6 && p.y > Y + 6 && p.y < Y + H - 6 { continue }
            let band = sinf(p.bx * 0.0032 - p.by * 0.0014 - t * 0.34 + sinf(p.by * 0.0022 + t * 0.14) * 1.6)
            let spd = min(1, sqrtf(p.vx * p.vx + p.vy * p.vy) / 420)
            var b = 0.07 + 0.1 * powf(max(0, band), 1.5) + 0.45 * spd + near * 0.12
            if clearFade > 0, !C.isEmpty {
                // the nearest text block: inside or within 34 px fades out, quadratic
                var dmin: Float = 1e9
                for (x0, y0, x1, y1) in C {
                    let dx = max(x0 - p.x, 0, p.x - x1), dy = max(y0 - p.y, 0, p.y - y1)
                    dmin = min(dmin, sqrtf(dx * dx + dy * dy))
                }
                // a quiet, not a hole on the TV: dots under text drop to the floor, easing back over the reach
                if dmin < clearReach { let u = dmin / clearReach, e = u * u * (3 - 2 * u); b *= 1 - clearFade * (1 - clearFloor) * (1 - e) }
            }
            if let Q = quiet, CGFloat(p.x) > Q.minX, CGFloat(p.x) < Q.maxX, CGFloat(p.y) > Q.minY, CGFloat(p.y) < Q.maxY { b *= 0.35 }
            if b < 0.045 { continue }
            if let m = mask, m.covers(p.x, p.y) { continue }
            if railRow >= 0, railRow < rc {
                // the rail: the current row's dot larger and lit
                let on = railRow == ri % rc
                b = max(b, railK * (on ? 0.95 : 0.38))
                if railK > 0.5 { addDot(p, b, on ? 2.4 : 0.6, W, Hh); continue }
            } else if railK > 0 { b *= 1 - 0.65 * railK }
            let q = Int(min(16, (min(0.8, b * 2) * 16).rounded())), rad = CGFloat(1.1 + 1.4 * min(1, b * 2) + spd * 0.6)
            let rect = CGRect(x: CGFloat(p.x) - rad, y: CGFloat(p.y) - rad, width: rad * 2, height: rad * 2)
            if let pal = palette {
                tonePaths[pal.tone(x: p.bx, y: p.by, width: W, height: Hh) * 17 + q].addEllipse(in: rect)
                if let pp = prev { prevPaths[pp.tone(x: p.bx, y: p.by, width: W, height: Hh) * 17 + q].addEllipse(in: rect) }
            } else {
                buckets[q].addEllipse(in: rect)
            }
        }
    }

    private var lastRail: (count: Int, index: Int) = (0, 0)
    /// A held dot's light: the band only.
    private func b0(_ p: Dot, _ t: Float) -> Float {
        let band = sinf(p.bx * 0.0032 - p.by * 0.0014 - t * 0.34 + sinf(p.by * 0.0022 + t * 0.14) * 1.6)
        return 0.07 + 0.1 * powf(max(0, band), 1.5)
    }
    private func addDot(_ p: Dot, _ b: Float, _ extra: CGFloat, _ W: Float, _ Hh: Float) {
        let q = Int(min(16, (min(0.8, b * 2) * 16).rounded())), rad = CGFloat(1.1 + 1.4 * min(1, b * 2)) + extra
        let rect = CGRect(x: CGFloat(p.x) - rad, y: CGFloat(p.y) - rad, width: rad * 2, height: rad * 2)
        if let pal = palette {
            tonePaths[pal.tone(x: p.bx, y: p.by, width: W, height: Hh) * 17 + q].addEllipse(in: rect)
            if let pp = prev { prevPaths[pp.tone(x: p.bx, y: p.by, width: W, height: Hh) * 17 + q].addEllipse(in: rect) }
        } else { buckets[q].addEllipse(in: rect) }
    }

    func draw(in ctx: inout GraphicsContext) {
        if size != ctx.clipBoundingRect.size { build(ctx.clipBoundingRect.size) }
        presence += ((gone ? 0 : 1) - presence) * (gone ? 0.25 : 0.06)
        if presence < 0.01 { return }
        ctx.opacity = presence
        let k = min(1, Date().timeIntervalSince(fadeStart) / 0.52)
        if let pal = palette {
            func fill(_ paths: [Path], _ tones: [SIMD3<Float>], _ a: Double) {
                for (j, t) in tones.enumerated() {
                    let c = Color(red: Double(t.x), green: Double(t.y), blue: Double(t.z))
                    for q in 1..<17 { ctx.fill(paths[j * 17 + q], with: .color(c.opacity(Double(q) / 16 * a))) }
                }
            }
            if let pp = prev, k < 1, !prevPaths.isEmpty { fill(prevPaths, pp.tones, 1 - k) }
            fill(tonePaths, pal.tones, prev == nil ? 1 : k)
        } else {
            for q in 1..<buckets.count { ctx.fill(buckets[q], with: .color(lamp.opacity(Double(q) / 16))) }
        }
    }
}


/// What the field reads every frame. A plain reference, not observed: geometry updates land here without
/// re-rendering the screen (writing them into @State re-ran the whole wheel every animation frame).
final class FieldStage {
    var frames: [AnyHashable: CGRect] = [:]
    var focused: AnyHashable?
    var text: [String: CGRect] = [:]
    var settled = false
    var pointer: CGPoint?
    var quiet: CGRect?
    var mask: PersonMask?
    var rail: (count: Int, index: Int)?
    /// Set to log the field's frame rate every few seconds ("[dion] fps: <name> 58").
    var name: String?
    var lastLog = Date.distantPast
    /// The field drawn for this stage, so a hand-off can read its dots.
    weak var field: DotField?
    /// The page's dots, where they are now (screen points).
    func snapshot() -> [CGPoint] { field?.positions() ?? [] }
    /// Hide the page's own dots while they are elsewhere (in the player's sphere), and bring them back.
    func handOff(_ away: Bool) { field?.gone = away }
    /// A row slide: layout reports the focused card already at the margin, so the field replays the move itself,
    /// carrying the obstacle from where the card was to where it lands, and the card sweeps through the dots.
    private var sweep: (dx: CGFloat, start: Date)?
    func sweep(dx: CGFloat) {
        let left = sweepLeft(Date())
        sweep = (dx + left, Date())
    }
    private func sweepLeft(_ now: Date) -> CGFloat {
        guard let s = sweep else { return 0 }
        let p = min(1, now.timeIntervalSince(s.start) / 0.65)
        if p >= 1 { sweep = nil; return 0 }
        let e = 1 - pow(1 - p, 3)   // ease out, close to the row's spring
        return s.dx * CGFloat(1 - e)
    }
    func focusRect(at now: Date) -> CGRect? {
        guard let r = focused.flatMap({ frames[$0] }) else { return nil }
        return r.offsetBy(dx: sweepLeft(now), dy: 0)
    }
}

/// The field drawn behind a screen, reading the focused rect and the text rects (in the "stage" space) live.
struct DotFieldView: View {
    let stage: FieldStage
    /// The art whose colours the dots take (v1.7 item 6); nil keeps them lamp gold.
    var art: String? = nil
    var spacing: Float? = nil
    var clearReach: Float = 60
    var clearFloor: Float = 0.3
    var reach: Float = 70
    @State private var field = DotField()

    var body: some View {
        TimelineView(.animation) { tl in
            Canvas(rendersAsynchronously: true) { ctx, _ in
                if stage.field !== field { stage.field = field }
                field.clear = Array(stage.text.values)
                field.settled = stage.settled
                field.spacing = spacing; field.clearReach = clearReach; field.clearFloor = clearFloor; field.reach = reach
                field.pointer = stage.pointer; field.quiet = stage.quiet; field.mask = stage.mask; field.rail = stage.rail
                field.step(to: tl.date, focus: stage.focusRect(at: tl.date))
                if let n = stage.name, tl.date.timeIntervalSince(stage.lastLog) > 4 {
                    stage.lastLog = tl.date
                    FileHandle.standardError.write(Data("[dion] fps: \(n) \(Int(field.fps)), \(field.count) dots, \(stage.text.count) quiet zones\n".utf8))
                }
                field.draw(in: &ctx)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        #if canImport(UIKit)
        .task(id: art) { field.setPalette(await Accent.palette(art)) }
        #endif
    }
}

#endif
