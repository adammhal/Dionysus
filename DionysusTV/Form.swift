import SwiftUI
import QuartzCore

// Form (Home spec §6, v1.7 items 1–6): a title opens out of its card. The card breaks into dots, the dots fly on
// curves and build the title's logo where it sits on the page, Home dims under it, the page fades in, and the real
// logo takes over from the dots. Back reverses it into the card. Titles open as a layer over the tabs (not a
// navigation push) so Home is really there to dim, and the stack of pages crossfades in place.

@MainActor @Observable
final class FormState {
    static let shared = FormState()

    struct Entry: Identifiable, Equatable {
        let id = UUID()
        let item: MediaItem
        static func == (a: Entry, b: Entry) -> Bool { a.id == b.id }
    }
    enum Phase { case idle, opening, open, closing }

    private(set) var stack: [Entry] = []
    /// The page for the card focus rests on, built ahead and kept hidden, so Enter only shows it (building it in
    /// the frame of the press was the one stall left in Form, 2026-12-14).
    private(set) var preloaded: Entry?
    func preload(_ item: MediaItem) {
        guard phase == .idle, preloaded?.item.key != item.key else { return }
        preloaded = Entry(item: item)
    }
    private(set) var phase: Phase = .idle
    /// Open progress, 0 to 1 (spec p). Closing runs its own q, 0 to 1.
    private(set) var p: Double = 1
    private(set) var q: Double = 0
    /// The card the title came out of: hidden while its dots are elsewhere.
    private(set) var hiddenFid: String?

    // read every frame by the dots, never observed
    @ObservationIgnored var lastCard: (fid: String, rect: CGRect)?
    @ObservationIgnored var cardRects: [String: CGRect] = [:]
    @ObservationIgnored private(set) var dots: [FormDot] = []
    @ObservationIgnored private var dimStart = 1.0
    @ObservationIgnored private var dir = 1.0
    @ObservationIgnored private var speed = 1.0
    /// An arrow during the close: everything settles where it is in 0.22 s (the dots fade in place; chasing a card
    /// that Home was already moving looked wrong, Adam 2026-12-14).
    private(set) var cut: Double?
    @ObservationIgnored private var cutQ = 0.0
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var last: CFTimeInterval = 0
    @ObservationIgnored private var dotsTask: Task<Void, Never>?

    var isOpen: Bool { !stack.isEmpty }
    var animating: Bool { phase == .opening || phase == .closing }

    // MARK: open, back, close

    func open(_ item: MediaItem) {
        switch phase {
        case .open:
            // from a row inside a title page: the page swaps in place with a crossfade (spec §6.5)
            withAnimation(.easeInOut(duration: 0.4)) { stack.append(Entry(item: item)) }
            return
        case .opening:
            return
        case .closing:
            // Enter during a close cuts it short; Home goes on from where it is
            dimStart = homeAlpha
            finishClose()
        case .idle:
            dimStart = 1
        }
        let card = lastCard
        logoRect = nil
        hiddenFid = card?.fid
        // the page built ahead becomes the open one: the same view, so nothing is built now
        if let pre = preloaded, pre.item.key == item.key { stack = [pre] } else { stack = [Entry(item: item)] }
        preloaded = nil
        dots = []
        p = 0; dir = 1; speed = 1
        phase = .opening
        guard let c = card else { start(); return }
        cardRects[c.fid] = c.rect; lastCardRect = c.rect
        if let t = FormLogo.ready(item) { dots = makeDots(t, item: item, from: c.rect); start(); return }
        // not made yet: the clock waits for the dots up to 300 ms (the card is still there), then goes anyway
        dotsTask?.cancel()
        dotsTask = Task { [weak self] in
            let t0 = Date()
            let made = Task { await FormLogo.target(for: item) }
            while FormLogo.ready(item) == nil, Date().timeIntervalSince(t0) < 0.3 { try? await Task.sleep(for: .milliseconds(20)) }
            guard let self, !Task.isCancelled, self.phase == .opening else { return }
            if let t = FormLogo.ready(item) { self.dots = self.makeDots(t, item: item, from: c.rect) }
            self.start()
            if self.dots.isEmpty {
                let t = await made.value
                // late: only if the dots can still make the flight
                if !Task.isCancelled, self.phase == .opening, self.p < 0.3 { self.dots = self.makeDots(t, item: item, from: c.rect) }
            }
        }
    }

    /// Back from the top page.
    func back() {
        if stack.count > 1 {
            withAnimation(.easeInOut(duration: 0.4)) { _ = stack.popLast() }
            return
        }
        switch phase {
        case .opening:
            // reverses from this exact frame
            dir = -1
        case .open:
            q = 0; dir = 1; speed = 1
            phase = .closing
            start()
        default: break
        }
    }

    /// An arrow during the close: Home already has input; the close finishes in about .6 s.
    func hurry() { if phase == .closing, cut == nil { cutQ = q; cut = 0 } }

    private func finishClose() {
        stack = []; dots = []; hiddenFid = nil
        phase = .idle; p = 1; q = 0; cut = nil
        stop()
    }

    // MARK: the clock

    private func start() {
        last = 0
        guard link == nil else { return }
        let l = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }
    private func stop() { link?.invalidate(); link = nil }

    fileprivate func tick(_ t: CFTimeInterval) {
        defer { last = t }
        guard last > 0 else { return }
        let dt = min(1.0 / 20, t - last)
        switch phase {
        case .opening:
            p = min(1, max(0, p + dir * dt / 1.5))
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-formDemo") { Hitch.shared.label = "p\(Int(p * 10))" }
            #endif
            if p >= 1 {
                phase = .open; stop()
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-formDemo") { Hitch.shared.label = "opened" }
                #endif
            }
            if p <= 0, dir < 0 { finishClose() }
        case .closing:
            if let c = cut {
                let n = min(1, c + dt / 0.22)
                cut = n
                if n >= 1 { finishClose() }
            } else {
                q = min(1, q + speed * dt / 1.9)
                if q >= 1 { finishClose() }
            }
        default: stop()
        }
    }

    // MARK: what each part shows

    /// Home under the page (spec §6.1, §6.2): dims to .28, hidden once the page is opaque; comes back on close.
    var homeAlpha: Double {
        switch phase {
        case .idle: return 1
        case .opening: return p >= 0.8 ? 0 : dimStart + (0.28 - dimStart) * ramp(p, 0.12, 0.40)
        case .open: return 0
        case .closing:
            let base = q < 0.26 ? 0 : 0.28 + 0.72 * ramp(q, 0.26, 0.70)
            return cut.map { base + (1 - base) * $0 } ?? base
        }
    }
    /// The page as a whole.
    var pageAlpha: Double {
        switch phase {
        // never quite zero while opening: tvOS will not focus an invisible view, and with nothing focused Back
        // left the app instead of reversing the opening (Adam, 2026-12-14)
        case .opening: return max(0.02, ease(ramp(p, 0.46, 0.80)))
        case .closing: return (1 - ease(ramp(q, 0.36, 0.72))) * (1 - (cut ?? 0))
        default: return 1
        }
    }
    enum Part { case page, logo, meta, keys, overview, ratings, sections }
    func alpha(_ part: Part) -> Double {
        if part == .page { return pageAlpha }
        switch phase {
        case .opening:
            switch part {
            case .page: return pageAlpha
            case .logo: return dots.isEmpty ? ramp(p, 0.62, 0.86) : ramp(p, 0.78, 0.96)
            case .meta: return ramp(p, 0.70, 0.84)
            case .keys: return max(0.02, ramp(p, 0.74, 0.88))
            case .overview: return ramp(p, 0.78, 0.92)
            case .ratings: return ramp(p, 0.82, 0.96)
            case .sections: return ramp(p, 0.86, 1.0)
            }
        case .closing:
            switch part {
            case .page: return pageAlpha
            case .logo: return 1 - ramp(q, 0.12, 0.26)
            case .meta: return 1 - ramp(q, 0.0, 0.12)
            case .keys: return 1 - ramp(q, 0.05, 0.17)
            case .overview: return 1 - ramp(q, 0.10, 0.22)
            case .ratings: return 1 - ramp(q, 0.15, 0.30)
            case .sections: return 1 - ramp(q, 0.0, 0.14)
            }
        default: return 1
        }
    }
    /// The card the dots came from: fades out as it breaks, in as they land.
    var cardAlpha: Double {
        switch phase {
        case .opening: return 1 - ramp(p, 0, 0.12)
        case .open: return 0
        case .closing: let a = ramp(q, 0.74, 0.96); return cut.map { a + (1 - a) * $0 } ?? a
        case .idle: return 1
        }
    }
    /// Home takes input again once the close has started.
    var homeLive: Bool { phase == .idle || phase == .closing }

    // MARK: the dots

    private func makeDots(_ logo: FormLogo.Target, item: MediaItem, from card: CGRect) -> [FormDot] {
        guessRect = logo.rect
        var rng = SeededRandom(seed: UInt64(abs(item.id)) &+ 7)
        return logo.points.map { t in
            let o = CGPoint(x: card.minX + CGFloat(rng.next()) * card.width, y: card.minY + CGFloat(rng.next()) * card.height)
            return FormDot(origin: o, uv: t.uv, colour: t.colour,
                           delay: 0.04 + rng.next() * 0.26, bend: (rng.next() - 0.5) * 0.7, size: 2.2 + rng.next() * 1.2)
        }
    }

    /// Where each dot is now, and how visible. Positions are in screen points.
    func dotState(_ d: FormDot) -> (CGPoint, Double)? {
        switch phase {
        case .opening, .open:
            let pp = phase == .open ? 1 : p
            let span = 0.45
            let t = ease(min(1, max(0, (pp - d.delay) / span)))
            let a = ramp(pp, 0, 0.06) * (1 - ramp(pp, 0.80, 0.96))
            guard a > 0.001 else { return nil }
            return (curve(d.origin, target(d), d.bend, t), a)
        case .closing:
            let q = cut == nil ? self.q : cutQ
            let card = hiddenFid.flatMap { cardRects[$0] }
            // the dots follow the card's live place if Home's rows moved
            let home: CGPoint
            if let c = card, let first = lastCardRect {
                home = CGPoint(x: c.minX + (d.origin.x - first.minX) / max(1, first.width) * c.width,
                               y: c.minY + (d.origin.y - first.minY) / max(1, first.height) * c.height)
            } else { home = d.origin }
            let t = ease(min(1, max(0, (q - 0.26 - (d.delay - 0.04) * 0.6) / 0.40)))
            let a = ramp(q, 0.12, 0.26) * (1 - ramp(q, 0.80, 0.96)) * (1 - (cut ?? 0))
            guard a > 0.001 else { return nil }
            return (curve(target(d), home, -d.bend, t), a)
        case .idle: return nil
        }
    }
    @ObservationIgnored var lastCardRect: CGRect?
    /// Where the real logo is drawn on the page (reported by TitleMark); the dots land on exactly that. Until it is
    /// drawn, where the page's logo slot puts it.
    @ObservationIgnored var logoRect: CGRect?
    @ObservationIgnored private var guessRect: CGRect = FormLogo.slot
    private func target(_ d: FormDot) -> CGPoint {
        let r = logoRect ?? guessRect
        return CGPoint(x: r.minX + d.uv.x * r.width, y: r.minY + d.uv.y * r.height)
    }

    private func curve(_ a: CGPoint, _ b: CGPoint, _ bend: Double, _ t: Double) -> CGPoint {
        let mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2
        let dx = b.x - a.x, dy = b.y - a.y
        let c = CGPoint(x: mx - dy * bend, y: my + dx * bend)
        let u = 1 - t
        return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
    }
}

private final class Ticker: NSObject {
    weak var owner: FormState?
    init(_ o: FormState) { owner = o }
    @MainActor @objc func tick(_ l: CADisplayLink) { owner?.tick(l.timestamp) }
}

struct FormDot { let origin: CGPoint; let uv: CGPoint; let colour: Color; let delay: Double; let bend: Double; let size: Double }

func ramp(_ x: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (x - a) / (b - a))) }
func ease(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }

struct SeededRandom {
    var s: UInt64
    init(seed: UInt64) { s = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s % 1_000_000) / 1_000_000 }
}

// MARK: - The logo the dots build

/// Where the logo sits on the title page (v1.9 board: a 560 x 180 slot at 120, 170, bottom left), and points on
/// it with the colour of the pixel each one lands on. Dark strokes are lifted to OKLCH L .66 (spec §6.1).
enum FormLogo {
    /// A point on the logo, as a fraction of its width and height, so it lands wherever the real logo is drawn.
    struct Point { let uv: CGPoint; let colour: Color }
    struct Target { let rect: CGRect; let points: [Point] }
    static let slot = CGRect(x: 120, y: 170, width: 560, height: 180)

    /// Made once per title, while focus rests on its card, so the dots are ready the moment it opens.
    @MainActor private static var cache: [String: Target] = [:]
    @MainActor private static var making: [String: Task<Target, Never>] = [:]
    @MainActor static func prefetch(_ item: MediaItem) { _ = task(item) }
    @MainActor static func ready(_ item: MediaItem) -> Target? { cache[item.key] }
    @MainActor static func target(for item: MediaItem) async -> Target { if let t = cache[item.key] { return t }; return await task(item).value }
    @MainActor private static func task(_ item: MediaItem) -> Task<Target, Never> {
        if let t = making[item.key] { return t }
        let t = Task { @MainActor in
            let v = await make(item)
            cache[item.key] = v
            return v
        }
        making[item.key] = t
        return t
    }

    @MainActor private static func make(_ item: MediaItem) async -> Target {
        let extras = await MediaDetailsService.shared.extras(for: item)
        if let url = extras.logoPath.flatMap({ tmdbURL($0, "w780") }), let img = await ArtMemo.load(url), let cg = img.cgImage {
            let w = CGFloat(cg.width), h = CGFloat(cg.height)
            let k = min(slot.width / w, slot.height / h)
            let rect = CGRect(x: slot.minX, y: slot.maxY - h * k, width: w * k, height: h * k)
            return Target(rect: rect, points: await Task.detached(priority: .userInitiated) { sample(cg, in: rect) }.value)
        }
        // no logo: the name in big type, as TitleMark draws it
        let rect = CGRect(x: slot.minX, y: slot.maxY - 110, width: slot.width, height: 110)
        guard let cg = renderName(item.title, size: rect.size) else { return Target(rect: rect, points: []) }
        return Target(rect: rect, points: await Task.detached(priority: .userInitiated) { sample(cg, in: rect) }.value)
    }

    @MainActor private static func renderName(_ s: String, size: CGSize) -> CGImage? {
        let r = UIGraphicsImageRenderer(size: size)
        let img = r.image { _ in
            var pt: CGFloat = 84
            var attrs: [NSAttributedString.Key: Any] = [:]
            repeat {
                attrs = [.font: UIFont.systemFont(ofSize: pt, weight: .bold), .foregroundColor: UIColor(red: 244 / 255, green: 239 / 255, blue: 230 / 255, alpha: 1)]
                if (s as NSString).size(withAttributes: attrs).width <= size.width || pt < 40 { break }
                pt -= 4
            } while true
            let h = (s as NSString).size(withAttributes: attrs).height
            (s as NSString).draw(at: CGPoint(x: 0, y: size.height - h), withAttributes: attrs)
        }
        return img.cgImage
    }

    nonisolated static func sample(_ cg: CGImage, in rect: CGRect) -> [Point] {
        var step: CGFloat = 4
        var out: [Point] = []
        for _ in 0..<5 {
            out = grid(cg, rect: rect, step: step)
            if out.count <= 1800 { break }
            step += 1
        }
        return out
    }

    /// One point per cell where the logo has ink. Each cell is read at 3 x 3 and keeps its strongest pixel, so a
    /// thin line (Dune's "PART TWO") still gets its dots instead of averaging away.
    nonisolated private static func grid(_ cg: CGImage, rect: CGRect, step: CGFloat) -> [Point] {
        let cols = max(1, Int(rect.width / step)), rows = max(1, Int(rect.height / step))
        let k = 3, W = cols * k, H = rows * k
        var px = [UInt8](repeating: 0, count: W * H * 4)
        guard let ctx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        var out: [Point] = []
        for y in 0..<rows {
            for x in 0..<cols {
                var best = 0, bi = 0
                for dy in 0..<k { for dx in 0..<k {
                    let i = ((y * k + dy) * W + (x * k + dx)) * 4
                    if Int(px[i + 3]) > best { best = Int(px[i + 3]); bi = i }
                } }
                let a = Double(best) / 255
                guard a > 0.4 else { continue }
                // un-premultiply, then lift dark strokes so they read on the black page
                var r = Double(px[bi]) / a, g = Double(px[bi + 1]) / a, b = Double(px[bi + 2]) / a
                var (L, A, B) = OK.lab(r, g, b)
                if L < 0.66 { L = 0.66 }
                let lin = OK.rgb(L, A, B)
                r = OK.srgb(min(1, max(0, lin.0))); g = OK.srgb(min(1, max(0, lin.1))); b = OK.srgb(min(1, max(0, lin.2)))
                // the bitmap's first row is the logo's top row (flipping it drew the logo upside down: "D∩UE", with
                // "PART TWO" mirrored above it, 2026-12-14)
                let uv = CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(cols), y: (CGFloat(y) + 0.5) / CGFloat(rows))
                out.append(Point(uv: uv, colour: Color(red: r / 255, green: g / 255, blue: b / 255)))
            }
        }
        return out
    }
}

// MARK: - The layer

/// The title pages, over the tabs. Each page keeps its state under the one above it.
struct FormHost: View {
    @State private var form = FormState.shared
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(form.stack + (form.preloaded.map { [$0] } ?? [])) { e in
                let top = e.id == form.stack.last?.id
                TitleView(item: e.item)
                    .environment(\.formTop, top)
                    .environment(\.formBack, { FormState.shared.back() })
                    .environment(\.fieldsPaused, !top)
                    .opacity(top ? 1 : 0)
                    .disabled(!top || form.phase == .closing)
            }
            // pinned to the screen like the page (its container sits 30 pt off): the dots, the card and the logo all
            // use screen points, so the dots land 1 to 1 on the logo (they were 30 pt above it, 2026-12-14)
            if form.animating { FormDots().modifier(PinToScreen()) }
        }
        .ignoresSafeArea()
    }
}

/// The page's own fade in and out; only the top page reads the clock.
private struct PageFade: ViewModifier {
    let top: Bool
    func body(content: Content) -> some View {
        if top { content.modifier(PageFadeLive()) } else { content }
    }
}
private struct PageFadeLive: ViewModifier {
    @State private var form = FormState.shared
    func body(content: Content) -> some View { content.opacity(form.pageAlpha) }
}

private struct FormDots: View {
    var body: some View {
        TimelineView(.animation) { _ in
            Canvas { ctx, _ in
                let f = FormState.shared
                for d in f.dots {
                    guard let (pt, a) = f.dotState(d) else { continue }
                    ctx.opacity = a
                    ctx.fill(Path(ellipseIn: CGRect(x: pt.x - d.size / 2, y: pt.y - d.size / 2, width: d.size, height: d.size)), with: .color(d.colour))
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

// MARK: - Hooks for the page and the cards

private struct FormTopKey: EnvironmentKey { static let defaultValue = false }
private struct FormBackKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues {
    var formTop: Bool { get { self[FormTopKey.self] } set { self[FormTopKey.self] = newValue } }
    var formBack: (() -> Void)? { get { self[FormBackKey.self] } set { self[FormBackKey.self] = newValue } }
}

/// A part of the title page: fades on the Form timeline while it is the page being opened or closed. One structure
/// whether or not it is the top page: switching between two (the page built ahead becoming the open one) rebuilt
/// every part of the page in that frame (174 ms, 2026-12-14).
struct FormPart: ViewModifier {
    let part: FormState.Part
    @Environment(\.formTop) private var top
    @State private var form = FormState.shared
    func body(content: Content) -> some View { content.opacity(top ? form.alpha(part) : 1) }
}
extension View { func formPart(_ p: FormState.Part) -> some View { modifier(FormPart(part: p)) } }

/// Home under the pages: dims, hides, and comes back with the close.
struct FormDim: ViewModifier {
    @State private var form = FormState.shared
    @Environment(\.fieldsPaused) private var paused
    func body(content: Content) -> some View {
        content
            // Home's own field stops while a page covers it (it kept drawing 2419 dots under the page)
            .environment(\.fieldsPaused, paused || form.phase == .open)
            // dimmed under a black layer, not by fading the whole of Home as a group (that drew all of Home off
            // screen every frame of the opening); hidden outright once the page covers it
            .overlay { if form.homeAlpha < 1 { Color.black.opacity(1 - form.homeAlpha).ignoresSafeArea().allowsHitTesting(false) } }
            .opacity(form.homeAlpha <= 0.001 ? 0 : 1)
            .disabled(!form.homeLive)
            .onMoveCommand { _ in form.hurry() }
    }
}

/// A card that a title can open out of. Reports where it is, and hides while its dots are away.
struct FormCard: ViewModifier {
    let fid: String?
    let focused: Bool
    let whole: CGRect
    /// The part of the card the dots come out of (the poster, not the Top 10 numeral or the words under it).
    var art: ((CGRect) -> CGRect)? = nil
    private var frame: CGRect { art?(whole) ?? whole }
    @State private var form = FormState.shared
    func body(content: Content) -> some View {
        content
            .opacity(fid != nil && form.hiddenFid == fid ? form.cardAlpha : 1)
            .onChange(of: focused, initial: true) { _, f in
                guard let fid else { return }
                if f { form.lastCard = (fid, frame); form.lastCardRect = frame }
                else if form.lastCard?.fid == fid, form.phase == .idle { form.lastCard = nil }
            }
            .onChange(of: whole) { _, _ in
                let r = frame
                guard let fid else { return }
                if focused { form.lastCard = (fid, r); if form.phase == .idle { form.lastCardRect = r } }
                if form.hiddenFid == fid, form.cut == nil { form.cardRects[fid] = r }
            }
    }
}
