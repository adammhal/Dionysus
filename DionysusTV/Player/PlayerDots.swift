import SwiftUI

// The player's one set of dots (design language v1.4 items 1–4, v1.5 items 2–4), from DesignLab's PlayerCheck,
// which held 60 fps on Goobert. A plain model: remote events and the engine's clock write into it without
// re-rendering anything; the Canvas reads it every frame.

let PW: Double = 1920, PH: Double = 1080
private let gold = Color(red: 243 / 255, green: 217 / 255, blue: 164 / 255)

// the sphere
private let sphereCX = 960.0, sphereCY = 540.0, sphereR = 200.0
private let tilt = 0.42, spinRate = 0.45
/// The sphere holds at least this long, even when the stream is ready sooner.
let minHold = 1.25
private let springZeta = 0.9, springW = sqrt(150.0), springWd = sqrt(150.0) * sqrt(1 - 0.81)
/// Every landing spring has settled this long after landing begins (0.25 s max delay).
let landingLen = 1.65

// the scrubber
let slotCount = 141
let slotX0 = 120.0, slotStep = 12.0, scrubY = 920.0
private let liftHeight = 13.0

final class PlayDots {
    struct Dot { let ux, uy, uz: Double; let delay: Double; var slotX = 0.0, slotY = 0.0 }
    private(set) var dots: [Dot] = []

    // the media
    var duration = 2850.0
    /// The engine's time, written as it ticks.
    var engineTime = 0.0
    var playhead = 0.0
    var playing = false
    /// Seconds loaded past the playhead (from the engine's resident ranges).
    var bufferAhead = 0.0
    var introRange: ClosedRange<Double>?
    var chapterTimes: [Double] = []

    // the intro
    /// 0 to 1 while a cold start resolves: the sphere brightens and swells 12% with it.
    var progress = 0.0
    /// When the dots begin to land (model time), once the picture is ready.
    private(set) var landAt: Double?
    var landed: Bool { landAt.map { t >= $0 + landingLen } ?? false }
    /// Leaving: the scrubber's dots burst up and out, then spring home.
    private(set) var burstAt: Double?
    private var burstV: [(Double, Double)] = []

    // scrubbing
    var scrubPos: Double?
    var runLevel = 0, runDir = 0
    var showsEndTime = false
    var controlsOn = false, dotsAlpha = 0.0
    var lastInput = Date.distantPast, lastScrub = Date.distantPast, lastMove = Date.distantPast, moveRun = 0
    var glideFrom: Double?, glideT = 0.0
    var bump = 4.0, crest = -1.0, crestV = 0.0
    var liftTarget = 300.0, sheetOpen = false, chaptersTab = false, focusChapter: Int?, lift = 0.0
    /// Set by the view when the user confirms a scrub; the view seeks the engine.
    var pendingSeek: Double?

    private(set) var t = 0.0
    private var start: Date?, last: Date?

    init() {
        let n = 420, golden = Double.pi * (3 - sqrt(5.0))
        dots = (0..<n).map { i in
            let y = 1 - (2 * Double(i) + 1) / Double(n), r = sqrt(max(0, 1 - y * y)), phi = Double(i) * golden
            return Dot(ux: cos(phi) * r, uy: y, uz: sin(phi) * r, delay: Double.random(in: 0...0.25))
        }
    }

    /// The picture is ready: land the dots no sooner than the minimum hold. Each takes the scrubber column of its
    /// angle (clockwise from the top) at the moment it leaves.
    func ready() {
        guard landAt == nil else { return }
        let at = max(minHold, t)
        let angles = dots.map { d -> Double in
            let p = Self.project(d.ux, d.uy, d.uz, at, swell: 1)
            var th = atan2(p.0 - sphereCX, -(p.1 - sphereCY)); if th < 0 { th += 2 * .pi }
            return th
        }
        let order = angles.indices.sorted { angles[$0] < angles[$1] }
        for (rank, idx) in order.enumerated() {
            let sx = slotX0 + Double(min(slotCount - 1, rank * slotCount / dots.count)) * slotStep
            dots[idx].slotX = sx
            dots[idx].slotY = scrubY - lift(sx, playhead: playhead)
        }
        landAt = at
    }

    func burst() {
        guard burstAt == nil else { return }
        burstAt = t
        burstV = (0..<slotCount).map { _ in (Double.random(in: -900...900), -Double.random(in: 1600...3800)) }
    }

    static func project(_ ux: Double, _ uy: Double, _ uz: Double, _ time: Double, swell: Double) -> (Double, Double, Double) {
        let a = spinRate * time, b = tilt
        let x1 = ux * cos(a) + uz * sin(a), z1 = -ux * sin(a) + uz * cos(a)
        let y2 = uy * cos(b) - z1 * sin(b), z2 = uy * sin(b) + z1 * cos(b)
        return (sphereCX + sphereR * swell * x1, sphereCY + sphereR * swell * y2, z2)
    }

    func x(of seconds: Double) -> Double { slotX0 + seconds / max(1, duration) * Double(slotCount - 1) * slotStep }

    func lift(_ x: Double, playhead: Double, height: Double = 13) -> Double {
        let dx = abs(x - self.x(of: playhead)), range = 30 + 40 * height / liftHeight
        guard dx < range else { return 0 }
        let s = 1 - dx / range
        return height * s * s * (3 - 2 * s)
    }

    func scrubStep() -> Double {
        let now = Date(); moveRun = now.timeIntervalSince(lastMove) < 0.45 ? moveRun + 1 : 0; lastMove = now; lastScrub = now
        return moveRun < 3 ? 10 : moveRun < 8 ? 30 : 60
    }

    func advance(to date: Date) {
        if start == nil { start = date; last = date }
        let dt = min(0.1, max(0, date.timeIntervalSince(last ?? date)))
        last = date
        t = date.timeIntervalSince(start ?? date)
        if scrubPos == nil && glideFrom == nil { playhead = engineTime }
        if runLevel > 0, let p = scrubPos { scrubPos = min(duration, max(0, p + Double(runDir) * [0, 15, 45, 120][runLevel] * dt)); lastScrub = date }
        if glideFrom != nil { glideT += dt; if glideT >= 0.55 { glideFrom = nil } }
        lift += ((sheetOpen ? liftTarget : 0) - lift) * min(1, dt * 9)
        let crestTarget = focusChapter.flatMap { chapterTimes[safe: $0] } ?? scrubPos ?? shownHead
        if crest < 0 || scrubPos != nil && focusChapter == nil { crest = crestTarget }
        else { crestV += (-140 * (crest - crestTarget) - 2 * 0.85 * sqrt(140) * crestV) * dt; crest += crestV * dt }
        bump += (((scrubPos == nil && glideFrom == nil && focusChapter == nil) ? 4.0 : 13.0) - bump) * min(1, dt * 8)
    }

    func seek(_ seconds: Double) { scrubPos = min(duration, max(0, (scrubPos ?? playhead) + seconds)); lastScrub = Date() }
    func confirm() {
        if let p = scrubPos { glideFrom = playhead; glideT = 0; playhead = p; pendingSeek = p }
        scrubPos = nil; runLevel = 0
    }
    var shownHead: Double {
        guard let f = glideFrom else { return playhead }
        let k = min(1, glideT / 0.55), e = 1 - pow(1 - k, 3)
        return f + (playhead - f) * e
    }
    func cancelScrub() { scrubPos = nil; runLevel = 0 }
    func click(_ dir: Int) {
        if runLevel > 0 { if dir != runDir { runLevel = 0 } else { runLevel = min(3, runLevel + 1) }; lastScrub = Date(); return }
        seek(Double(dir) * scrubStep())
    }
    func hold(_ dir: Int) {
        if scrubPos == nil { scrubPos = playhead }
        if dir != runDir || runLevel == 0 { runDir = dir; runLevel = 1 } else { runLevel = min(3, runLevel + 1) }
        lastScrub = Date()
    }

    // MARK: drawing

    func draw(_ ctx: inout GraphicsContext) {
        if let b = burstAt { drawBurst(&ctx, t - b); return }
        guard let land = landAt, t >= land + landingLen else { drawIntro(&ctx); return }
        dotsAlpha += ((controlsOn || scrubPos != nil || sheetOpen ? 1 : 0) - dotsAlpha) * min(1, 1.0 / 60 * 7)
        guard dotsAlpha > 0.01 else { return }
        ctx.opacity = dotsAlpha
        drawScrubber(&ctx)
    }

    private func dot(_ p: inout Path, _ x: Double, _ y: Double, _ r: Double) { p.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }

    private func drawIntro(_ ctx: inout GraphicsContext) {
        var paths = [Path](repeating: Path(), count: 8)
        // a cold start: the sphere brightens and swells with the progress; it fades in over its first 0.4 s
        let swell = 1 + 0.12 * progress, glow = 0.75 + 0.25 * progress, appear = min(1, t / 0.4)
        for d in dots {
            let ts = (landAt ?? .infinity) + d.delay
            if t < ts {
                let p = Self.project(d.ux, d.uy, d.uz, t, swell: swell)
                let f = (p.2 + 1) / 2, q = min(3, Int(f * 4))
                dot(&paths[q], p.0, p.1, 1.2 + 1.8 * (Double(q) + 0.5) / 4)
            } else {
                let u = t - ts, s = Self.project(d.ux, d.uy, d.uz, ts, swell: swell)
                let f = exp(-springZeta * springW * u) * (cos(springWd * u) + springZeta * springW / springWd * sin(springWd * u))
                let x = d.slotX + (s.0 - d.slotX) * f, y = d.slotY + (s.1 - d.slotY) * f
                let g = min(1, u / 0.4), q = 4 + min(3, Int(g * 4))
                dot(&paths[q], x, y, 2.0 + 0.6 * (1 - g))
            }
        }
        for q in 0..<4 { ctx.fill(paths[q], with: .color(gold.opacity((0.22 + 0.78 * (Double(q) + 0.5) / 4) * glow * appear))) }
        for q in 4..<8 { let g = (Double(q - 4) + 0.5) / 4; ctx.fill(paths[q], with: .color(gold.opacity(0.6 * (1 - g) + 0.24 * g))) }
    }

    private func drawBurst(_ ctx: inout GraphicsContext, _ u: Double) {
        var p = Path()
        let k = 0.55, fade = max(0, 1 - u / 0.6)
        for i in 0..<slotCount {
            let (vx, vy) = burstV[safe: i] ?? (0, -2000)
            // flung up and out, slowing hard (a spring toward home that never gets there before it fades)
            let e = (1 - exp(-u / k * 3)) * k / 3
            dot(&p, slotX0 + Double(i) * slotStep + vx * e, scrubY + vy * e, 2.2)
        }
        ctx.fill(p, with: .color(gold.opacity(0.6 * fade)))
    }

    private func drawScrubber(_ ctx: inout GraphicsContext) {
        let playheadX = x(of: shownHead), bufferX = x(of: min(duration, playhead + bufferAhead))
        var played = Path(), rest = Path(), intro = Path(), marks = Path(), buffered = Path()
        let markSlots: Set<Int> = sheetOpen ? Set(chapterTimes.map { Int(($0 / max(1, duration) * Double(slotCount - 1)).rounded()) }) : []
        let focusSlot = focusChapter.flatMap { chapterTimes[safe: $0] }.map { Int(($0 / max(1, duration) * Double(slotCount - 1)).rounded()) }
        for i in 0..<slotCount {
            let x = slotX0 + Double(i) * slotStep
            let ts = Double(i) * duration / Double(slotCount - 1)
            let y = scrubY - lift - lift(x, playhead: crest, height: bump)
            if markSlots.contains(i) { dot(&marks, x, y, 2 + (chaptersTab ? 2.0 : 1.1) + (i == focusSlot ? 2.2 : 0)); continue }
            if x < playheadX { dot(&played, x, y, 2.5) }
            else if x <= bufferX { dot(&buffered, x, y, 2.2) }
            else if let r = introRange, r.contains(ts) { dot(&intro, x, y, 2) }
            else { dot(&rest, x, y, 2) }
        }
        ctx.fill(played, with: .color(.white.opacity(0.95)))
        ctx.fill(buffered, with: .color(.white.opacity(0.52)))
        ctx.fill(intro, with: .color(gold.opacity(0.42)))
        ctx.fill(rest, with: .color(gold.opacity(0.24)))
        ctx.fill(marks, with: .color(gold.opacity(chaptersTab ? 0.95 : 0.7)))
    }
}

/// The waiting ring (v1.4 item 9): a small chase of dots at the centre while a stall or a switch runs.
struct WaitRing: View {
    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate, c = CGPoint(x: size.width / 2, y: size.height / 2)
                for i in 0..<12 {
                    let a = Double(i) / 12 * 2 * .pi - .pi / 2
                    let phase = (t * 1.2 - Double(i) / 12).truncatingRemainder(dividingBy: 1)
                    let b = pow(1 - phase, 3)
                    let r = 2.0 + 2.2 * b
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x + cos(a) * 34 - r, y: c.y + sin(a) * 34 - r, width: 2 * r, height: 2 * r)),
                             with: .color(gold.opacity(0.25 + 0.75 * b)))
                }
            }
        }
        .frame(width: 100, height: 100)
        .allowsHitTesting(false)
    }
}
