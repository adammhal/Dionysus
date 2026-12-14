import SwiftUI

// The player's one set of dots (design language v1.4 items 1–4, v1.5 items 2–4), from DesignLab's PlayerCheck,
// which held 60 fps on Goobert. A plain model: remote events and the engine's clock write into it without
// re-rendering anything; the Canvas reads it every frame.

let PW: Double = 1920, PH: Double = 1080
private let gold = Theme.lamp
/// The lamp, darkened: not-yet-loaded dots, so they stay apart from the grey buffered ones on any picture.
private let deepGold = Color(red: 150 / 255, green: 118 / 255, blue: 62 / 255)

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
    /// The title's accent (v1.7 items 5 and 11), resolved before the player opens: the sphere, the ring, the
    /// scrub head, chapter marks and the unwatched dots take it; watched dots stay white.
    var accent: Color = Theme.lamp
    struct Dot {
        let ux, uy, uz: Double; let delay: Double
        var slotX = 0.0, slotY = 0.0
        /// Where it came from on the page, and where it was when it began to land or to go home.
        var ox = 0.0, oy = 0.0, sx = 0.0, sy = 0.0
        var ring = 0.0
        /// When it sets off from the page (wider than `delay`, which also times the landing and must stay short).
        var gather = 0.0
    }
    private(set) var dots: [Dot] = []

    // the media
    /// 0 until the engine knows it: a guessed length put a 32-minute resume two thirds along, then it jumped back.
    var duration = 0.0
    /// The engine's time, written as it ticks.
    var engineTime = 0.0
    var playhead = 0.0
    var playing = false
    /// Paused for real (not loading or waiting): the pause mark shows by the time.
    var paused = false
    /// The bar holds focus (not the keys): what is watched lights up, so you know where you are.
    var barFocused = true
    /// Seconds loaded past the playhead (from the engine's resident ranges).
    var bufferAhead = 0.0
    var introRange: ClosedRange<Double>?
    var chapterTimes: [Double] = []

    // the intro
    /// 0 to 1 while a cold start resolves: the sphere brightens and swells 12% with it.
    var progress = 0.0
    /// What the sphere and ring show: eases toward `progress`, so a step never jumps the shape.
    private(set) var shown = 0.0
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
    /// The words on the scrubber fade with the dots, frame by frame (no pop).
    private(set) var uiAlpha = 0.0
    var lastInput = Date.distantPast, lastScrub = Date.distantPast, lastMove = Date.distantPast, moveRun = 0
    var glideFrom: Double?, glideT = 0.0, glideLen = 0.55
    /// The length just arrived: the watched dots fill from the start up to where it resumes.
    func fillIn() { glideFrom = 0; glideT = 0; glideLen = 1.3 }
    var bump = 4.0, crest = -1.0, crestV = 0.0
    var liftTarget = 300.0, sheetOpen = false, chaptersTab = false, focusChapter: Int?, lift = 0.0
    /// Set by the view when the user confirms a scrub; the view seeks the engine.
    var pendingSeek: Double?
    var playAfterSeek = false

    private(set) var t = 0.0
    private var start: Date?, last: Date?

    /// `origin`: the page's own dots, where they are on screen. 420 of them leave home for the sphere; with none
    /// (a page without a field) they gather from a scatter across the screen.
    init(origin: [CGPoint] = []) {
        let n = 420, golden = Double.pi * (3 - sqrt(5.0))
        // from all over the screen (Adam, 2026-12-13): the page's dots taken evenly across a 21 x 12 grid, so the
        // ring gathers from every corner, not mostly from the middle
        let onScreen = origin.filter { $0.x > -20 && $0.x < PW + 20 && $0.y > -20 && $0.y < PH + 20 }
        var cells: [Int: [CGPoint]] = [:]
        for o in onScreen.shuffled() { cells[Int(max(0, min(20, o.x / PW * 21))) + 21 * Int(max(0, min(11, o.y / PH * 12))), default: []].append(o) }
        var pool: [CGPoint] = [], keys = Array(cells.keys).shuffled()
        while pool.count < n, !keys.isEmpty {
            keys = keys.filter { k in
                guard var c = cells[k], !c.isEmpty else { return false }
                pool.append(c.removeLast()); cells[k] = c; return true
            }
        }
        dots = (0..<n).map { i in
            let y = 1 - (2 * Double(i) + 1) / Double(n), r = sqrt(max(0, 1 - y * y)), phi = Double(i) * golden
            var d = Dot(ux: cos(phi) * r, uy: y, uz: sin(phi) * r, delay: Double.random(in: 0...0.25))
            d.gather = Double.random(in: 0...0.45)
            // short of page dots (or none, on a rebuilt player): the rest start anywhere on the screen
            if let o = pool[safe: i] { d.ox = o.x; d.oy = o.y } else { d.ox = .random(in: -40...(PW + 40)); d.oy = .random(in: -40...(PH + 40)) }
            d.ring = atan2(d.uy, d.ux)
            return d
        }
        // the ring: evenly spaced, in the order the dots already sit round the centre, so none crosses another
        // 141 places round it, the scrubber's own count: three dots share each, so the ring reads as dots, and each
        // place later becomes the scrubber column it lands on
        let order = dots.indices.sorted { dots[$0].ring < dots[$1].ring }
        for (rank, i) in order.enumerated() { dots[i].ring = Double(rank * slotCount / n) / Double(slotCount) * 2 * .pi - .pi / 2 }
    }

    /// The phase before landing, per dot: from the page to the sphere (a spring each, a little out of step), then,
    /// if the stream is not there within a second, the sphere flattens into the loading ring, lit with the progress.
    private static let gatherW = sqrt(45.0), gatherZ = 0.82
    private func early(_ d: Dot, _ time: Double, swell: Double) -> (Double, Double, Double, Double) {
        let s = Self.project(d.ux, d.uy, d.uz, time, swell: swell)
        let u = max(0, time - gatherStart - d.gather)
        let wd = Self.gatherW * sqrt(1 - Self.gatherZ * Self.gatherZ)
        let f = exp(-Self.gatherZ * Self.gatherW * u) * (cos(wd * u) + Self.gatherZ * Self.gatherW / wd * sin(wd * u))
        _ = s
        // each dot springs from its place on the page straight to its place on the ring (no sphere between)
        let a = d.ring
        let rx = sphereCX + cos(a) * sphereR, ry = sphereCY + sin(a) * sphereR
        let x = rx + (d.ox - rx) * f, y = ry + (d.oy - ry) * f
        // a still ring, lit clockwise from the top up to the progress, with a soft edge; on its way it keeps the
        // field's own soft look and takes the ring's light as it arrives
        let frac = (a + .pi / 2) / (2 * .pi)
        let lit = min(1, max(0, (shown - frac) * 25 + 0.5))
        let arrived = 1 - min(1, abs(f))
        let depth = -0.2 * (1 - arrived) + (lit * 1.6 - 0.6) * arrived
        return (x, y, depth, f)
    }
    /// 0 while it is a sphere, 1 once it is the ring: from one second in, over 0.6 s, unless it has landed.
    /// The sphere is gone (Adam, 2026-12-13): the dots go straight into the loading ring, then into the bar.
    private func ringBlend(_ time: Double) -> Double { 1 }

    /// The picture is ready: land the dots no sooner than the minimum hold. Each takes the scrubber column of its
    /// angle (clockwise from the top) at the moment it leaves.
    /// When the current gather began (0 for the first; later ones start where the bar is).
    private var gatherStart = 0.0
    /// Switching to another episode or film inside the player: the bar's dots gather back into the loading ring,
    /// which fills with the new stream and lands again once it can really play (Adam, 2026-12-13).
    func regather() {
        guard landAt != nil, leaveAt == nil else { return }
        for i in dots.indices {
            // from where each one sits on the bar now
            let x = dots[i].slotX
            dots[i].ox = x; dots[i].oy = scrubY - lift(x, playhead: crest, height: bump)
        }
        landAt = nil; gatherStart = t; progress = 0; shown = 0
        scrubPos = nil; runLevel = 0; glideFrom = nil; duration = 0; playhead = 0; engineTime = 0
    }
    func ready() {
        guard landAt == nil, leaveAt == nil else { return }
        // cached: the sphere only holds about 1.25 s in all
        let at = max(gatherStart + minHold, t)
        let angles = dots.map { d -> Double in
            let p = Self.project(d.ux, d.uy, d.uz, at, swell: 1)
            var th = atan2(p.0 - sphereCX, -(p.1 - sphereCY)); if th < 0 { th += 2 * .pi }
            return th
        }
        let order = angles.indices.sorted { angles[$0] < angles[$1] }
        for (rank, idx) in order.enumerated() {
            // from the ring: the column of its own ring place (clockwise from the top), so the ring unrolls into the bar
            let col = ringBlend(at) > 0.5 ? Int(((dots[idx].ring + .pi / 2) / (2 * .pi) * Double(slotCount)).rounded()) % slotCount : rank * slotCount / dots.count
            let sx = slotX0 + Double(min(slotCount - 1, col)) * slotStep
            dots[idx].slotX = sx
            // the resting bump (4), not the scrub bump (13): it landed high, then dropped as play began
            dots[idx].slotY = scrubY - lift(sx, playhead: playhead, height: 4)
        }
        landAt = at
        // the bar takes over from the landing fully shown and with the controls up: it started at 0 and waited for
        // the controls, so it vanished and came back a second after play began
        dotsAlpha = 1; controlsOn = true
        // each dot lands from wherever it is then (on the sphere or on the ring)
        for i in dots.indices { let p = early(dots[i], at + dots[i].delay, swell: 1 + 0.12 * shown); dots[i].sx = p.0; dots[i].sy = p.1 }
    }

    /// Back before the picture: the dots go home to the page, each from where it is.
    private(set) var leaveAt: Double?
    var goneHome: Bool { leaveAt.map { t > $0 + 0.75 } ?? false }
    func goHome() {
        guard leaveAt == nil else { return }
        for i in dots.indices {
            let p = landAt.map { landPos(dots[i], t, $0) } ?? { let e = early(dots[i], t, swell: 1 + 0.12 * shown); return (e.0, e.1) }()
            dots[i].sx = p.0; dots[i].sy = p.1
        }
        leaveAt = t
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

    func x(of seconds: Double) -> Double { duration > 0 ? slotX0 + seconds / duration * Double(slotCount - 1) * slotStep : slotX0 }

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
        shown += (progress - shown) * min(1, dt * 2.5)
        uiAlpha += ((controlsOn || scrubPos != nil || sheetOpen ? 1 : 0) - uiAlpha) * min(1, dt * 5)
        if scrubPos == nil && glideFrom == nil { playhead = engineTime }
        if runLevel > 0, let p = scrubPos { scrubPos = min(duration, max(0, p + Double(runDir) * [0, 15, 45, 120][runLevel] * dt)); lastScrub = date }
        if glideFrom != nil { glideT += dt; if glideT >= glideLen { glideFrom = nil; glideLen = 0.55 } }
        lift += ((sheetOpen ? liftTarget : 0) - lift) * min(1, dt * 9)
        let crestTarget = focusChapter.flatMap { chapterTimes[safe: $0] } ?? scrubPos ?? shownHead
        if crest < 0 || scrubPos != nil && focusChapter == nil { crest = crestTarget }
        else { crestV += (-140 * (crest - crestTarget) - 2 * 0.85 * sqrt(140) * crestV) * dt; crest += crestV * dt }
        // the fill to the resume spot is not a scrub: it stays at the low resting bump
        bump += (((scrubPos == nil && (glideFrom == nil || glideLen > 1) && focusChapter == nil) ? 4.0 : 13.0) - bump) * min(1, dt * 8)
    }

    func seek(_ seconds: Double) { scrubPos = min(duration, max(0, (scrubPos ?? playhead) + seconds)); lastScrub = Date() }
    func confirm() {
        if let p = scrubPos { glideFrom = playhead; glideT = 0; playhead = p; pendingSeek = p }
        scrubPos = nil; runLevel = 0
    }
    var shownHead: Double {
        guard let f = glideFrom else { return playhead }
        let k = min(1, glideT / glideLen), e = 1 - pow(1 - k, 3)
        return f + (playhead - f) * e
    }
    func cancelScrub() { scrubPos = nil; runLevel = 0 }
    func click(_ dir: Int, step: Double? = nil) {
        if runLevel > 0 { if dir != runDir { runLevel = 0 } else { runLevel = min(3, runLevel + 1) }; lastScrub = Date(); return }
        seek(Double(dir) * (step ?? scrubStep()))
    }
    /// A skip while playing: the played dots glide there as the engine seeks.
    func skip(to p: Double) { glideFrom = playhead; glideT = 0; playhead = p; engineTime = p }
    func hold(_ dir: Int) {
        if scrubPos == nil { scrubPos = playhead }
        if dir != runDir || runLevel == 0 { runDir = dir; runLevel = 1 } else { runLevel = min(3, runLevel + 1) }
        lastScrub = Date()
    }

    // MARK: drawing

    private func landPos(_ d: Dot, _ time: Double, _ land: Double) -> (Double, Double) {
        let ts = land + d.delay
        guard time >= ts else { let e = early(d, time, swell: 1 + 0.12 * shown); return (e.0, e.1) }
        let u = time - ts
        let f = exp(-springZeta * springW * u) * (cos(springWd * u) + springZeta * springW / springWd * sin(springWd * u))
        return (d.slotX + (d.sx - d.slotX) * f, d.slotY + (d.sy - d.slotY) * f)
    }

    func draw(_ ctx: inout GraphicsContext) {
        if let l = leaveAt { drawHome(&ctx, t - l); return }
        if let b = burstAt { drawBurst(&ctx, t - b); return }
        guard let land = landAt, t >= land + landingLen else { drawIntro(&ctx); return }
        dotsAlpha += ((controlsOn || scrubPos != nil || sheetOpen ? 1 : 0) - dotsAlpha) * min(1, 1.0 / 60 * 7)
        guard dotsAlpha > 0.01 else { return }
        ctx.opacity = dotsAlpha
        drawScrubber(&ctx)
    }

    private func dot(_ p: inout Path, _ x: Double, _ y: Double, _ r: Double) { p.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }

    private func drawIntro(_ ctx: inout GraphicsContext) {
        var paths = [Path](repeating: Path(), count: 8), watched = Path()
        // a cold start: the sphere brightens and swells with the progress
        let swell = 1 + 0.12 * shown, glow = 0.75 + 0.25 * shown
        for d in dots {
            if let land = landAt, t >= land + d.delay {
                let u = t - land - d.delay, p = landPos(d, t, land)
                let g = min(1, u / 0.4), q = 4 + min(3, Int(g * 4))
                // a dot landing in the watched part arrives white: the bar shows where you are from the first frame
                if d.slotX < x(of: playhead) { dot(&watched, p.0, p.1, 2.0 + 0.5 * g); continue }
                dot(&paths[q], p.0, p.1, 2.0 + 0.6 * (1 - g))
            } else {
                let p = early(d, t, swell: swell)
                // still on its way from the page: the field's own look, then the sphere's depth shading
                let f = (p.2 + 1) / 2, q = min(3, max(0, Int(f * 4)))
                let r = 1.2 + 1.8 * (Double(q) + 0.5) / 4
                dot(&paths[q], p.0, p.1, r * (1 - 0.35 * abs(p.3)))
            }
        }
        for q in 0..<4 { ctx.fill(paths[q], with: .color(accent.opacity((0.22 + 0.78 * (Double(q) + 0.5) / 4) * glow))) }
        for q in 4..<8 { let g = Double(q - 4) / 3; ctx.fill(paths[q], with: .color(accent.opacity(0.6 * (1 - g) + 0.45 * g))) }
        ctx.fill(watched, with: .color(Accent.lit(accent)))
    }

    /// Going home: a spring each, back to the dot it was on the page.
    private func drawHome(_ ctx: inout GraphicsContext, _ u: Double) {
        var p = Path()
        let w = sqrt(70.0), z = 0.9, wd = w * sqrt(1 - z * z)
        for d in dots {
            let v = max(0, u - d.delay * 0.4)
            let f = exp(-z * w * v) * (cos(wd * v) + z * w / wd * sin(wd * v))
            dot(&p, d.ox + (d.sx - d.ox) * f, d.oy + (d.sy - d.oy) * f, 2.0)
        }
        // they fade as they arrive, while the page's own field fades back in under them: one field again
        ctx.fill(p, with: .color(accent.opacity(0.55 * max(0, 1 - u / 0.85))))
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
        ctx.fill(p, with: .color(accent.opacity(0.6 * fade)))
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
        let sinceLand = landAt.map { min(1, max(0, (t - $0 - landingLen) / 0.5)) } ?? 1
        if barFocused && controlsOn && !sheetOpen && sinceLand > 0 {
            // focus on the bar: the watched dots light up with a soft halo under them (Adam, 2026-12-13)
            var halo = Path()
            for i in 0..<slotCount {
                let x = slotX0 + Double(i) * slotStep
                guard x < playheadX else { break }
                dot(&halo, x, scrubY - lift - lift(x, playhead: crest, height: bump), 6)
            }
            ctx.fill(halo, with: .color(Accent.lit(accent).opacity(0.16 * sinceLand)))
            ctx.fill(played, with: .color(Accent.lit(accent)))
            ctx.fill(played, with: .color(.white.opacity(sinceLand)))
        } else {
            ctx.fill(played, with: .color(Accent.lit(accent)))
        }
        // buffered reads as grey, not loaded as a darker gold, so the three hold apart over a bright picture too
        // the loaded-ahead grey fades in after landing (it switched on in one frame: the flicker)
        ctx.fill(buffered, with: .color(accent.opacity(0.45 * (1 - sinceLand))))
        ctx.fill(buffered, with: .color(.white.opacity(0.6 * sinceLand)))
        ctx.fill(intro, with: .color(accent.opacity(0.62)))
        ctx.fill(rest, with: .color(accent.opacity(0.45)))
        ctx.fill(marks, with: .color(accent.opacity(chaptersTab ? 0.95 : 0.7)))
    }
}

/// The waiting ring (v1.4 item 9): a small chase of dots at the centre while a stall or a switch runs.
struct WaitRing: View {
    var colour: Color = Theme.lamp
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
                             with: .color(colour.opacity(0.25 + 0.75 * b)))
                }
            }
        }
        .frame(width: 100, height: 100)
        .allowsHitTesting(false)
    }
}
