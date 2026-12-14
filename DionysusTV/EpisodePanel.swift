import SwiftUI

// Episode detail, design language v1.1 (Adam approved R12, 2026-12-12). Long-press an episode: a solid black
// surface grows out of its card, gold rim dots fly from the card's outline to the panel's, and the card's own
// still, name and overview lift to their places (FLIP). The rest fades in 0.22 s after the start. Close reverses
// it in 0.52 s with no bounce. Reference: outputs/plans/dionysus/ui/lab/r12-episode-detail.

enum Panel {
    static let rect = CGRect(x: 40, y: 40, width: 1840, height: 1000)
    static let radius: CGFloat = 40
    static let still = CGRect(x: 120, y: 110, width: 860, height: 484)
    static let column: CGFloat = 1040
    /// A spring, not a curve: interrupted, it turns round from where it is with its speed, never a jump.
    static let open = Animation.spring(response: 0.62, dampingFraction: 0.9)
    /// Back: settles into the card on a soft spring (no overshoot), so the last frames ease instead of stopping.
    static let close = Animation.spring(response: 0.5, dampingFraction: 1.0)
}

/// Where the lifted parts start: the focused card's still (as drawn, scaled 1.07), name and overview.
struct LiftFrom {
    var still: CGRect
    var name: CGRect
    var overview: CGRect
}

/// The episode's extra facts, from TMDB's episode endpoint with credits.
struct EpisodeExtras: Sendable {
    struct Person: Identifiable, Sendable { let id: String; let name: String; let role: String; let photo: String? }
    var air: String?
    var runtime: Int?
    var vote: Double?
    var director: String?
    var people: [Person] = []
}

actor EpisodeExtrasService {
    static let shared = EpisodeExtrasService()
    private var cache: [String: EpisodeExtras] = [:]

    private struct Raw: Decodable {
        struct P: Decodable { let id: Int; let name: String; let profile_path: String?; let job: String?; let character: String? }
        struct Credits: Decodable { let cast: [P]? }
        let air_date: String?
        let runtime: Int?
        let vote_average: Double?
        let crew: [P]?
        let guest_stars: [P]?
        let credits: Credits?
    }

    func extras(show: Int, season: Int, episode: Int) async -> EpisodeExtras {
        let key = "\(show)/\(season)/\(episode)"
        if let hit = cache[key] { return hit }
        let api = await SettingsManager.shared.tmdbApiKey
        guard let url = URL(string: "https://api.themoviedb.org/3/tv/\(show)/season/\(season)/episode/\(episode)?api_key=\(api)&append_to_response=credits"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return EpisodeExtras() }
        var out = EpisodeExtras(air: raw.air_date, runtime: raw.runtime, vote: raw.vote_average)
        let crew = raw.crew ?? []
        let directors = crew.filter { $0.job == "Director" }
        let writers = crew.filter { $0.job == "Writer" || $0.job == "Teleplay" || $0.job == "Story" }
        out.director = directors.first?.name
        var seen = Set<Int>()
        func add(_ p: Raw.P, _ role: String) {
            guard seen.insert(p.id).inserted else { return }
            out.people.append(.init(id: "\(p.id)", name: p.name, role: role, photo: p.profile_path))
        }
        // director, writer, main cast, then guest stars
        directors.forEach { add($0, "Director") }
        writers.forEach { add($0, "Writer") }
        (raw.credits?.cast ?? []).prefix(10).forEach { add($0, $0.character ?? "") }
        (raw.guest_stars ?? []).forEach { add($0, $0.character ?? "Guest") }
        cache[key] = out
        return out
    }
}

/// The panel itself. `lifted` drives the surface and the lifted parts; `shown` drives the rest.
struct EpisodePanel: View {
    let show: MediaItem
    let episode: Episode
    let from: LiftFrom
    let lifted: Bool
    let shown: Bool
    let closing: Bool
    let tint: Color
    let extras: EpisodeExtras?
    @ObservedObject var sources: SourcesModel
    let play: () -> Void
    let allSources: () -> Void
    var focus: FocusState<TitleView.Spot?>.Binding

    @State private var to: [String: CGRect] = [:]
    @State private var rim = RimDots()
    @State private var person = 0
    @State private var ovH: CGFloat = 54
    /// When the panel opened: late arrivals (the chips, the cast) still pop in, on the same clock.
    @State private var start = Date()

    var body: some View {
        ZStack(alignment: .topLeading) {
            surface
            RimCanvas(rim: rim)
            content
            lifts
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .defaultFocus(focus, aired ? .dPlay : .dSources)
        .onAppear { rim.open(card: from.still) }
        .onChange(of: closing) { _, c in if c { rim.close(card: from.still) } else { rim.reopen() } }
    }

    // MARK: the surface

    private var surface: some View {
        let r = lifted ? Panel.rect : from.still
        return RoundedRectangle(cornerRadius: lifted ? Panel.radius : 30, style: .continuous)
            .fill(Color(red: 8 / 255, green: 8 / 255, blue: 10 / 255))
            .frame(width: r.width, height: r.height)
            .offset(x: r.minX, y: r.minY)
    }

    // MARK: the lifted parts (FLIP): drawn at their panel size, scaled down onto the card while not lifted

    @ViewBuilder private var lifts: some View {
        // the still maps box to box
        let s = Panel.still
        let k = from.still.width / s.width
        ZStack(alignment: .bottomLeading) {
            // the row's own image first (already loaded, so nothing blinks), the sharper one over it when it lands
            Art(url: tmdbURL(episode.stillPath ?? show.backdropPath, "w780"))
            Art(url: tmdbURL(episode.stillPath ?? show.backdropPath, "w1280"))
            // the card's E badge, drawn at the size it will be once scaled onto the card, there only near the card
            Text("E\(episode.episodeNumber)").font(.system(size: 22 / k, weight: .heavy)).foregroundStyle(V1.ink)
                .padding(.horizontal, 12 / k).frame(height: 36 / k).background(.black.opacity(0.5), in: Capsule()).padding(14 / k)
                .opacity(lifted ? 0 : 1)
        }
            .frame(width: s.width, height: s.height)
            .background(Color.white.opacity(0.05))
            // corners match the card exactly once scaled down onto it (30 there), 30 in the panel
            .clipShape(RoundedRectangle(cornerRadius: lifted ? 30 : 30 / k, style: .continuous))
            .scaleEffect(x: lifted ? 1 : k, y: lifted ? 1 : from.still.height / s.height, anchor: .topLeading)
            .offset(x: lifted ? s.minX : from.still.minX, y: lifted ? s.minY : from.still.minY)
            .allowsHitTesting(false)
        // the name scales by its line height
        if let n = to["name"] {
            let k = from.name.height / max(1, n.height)
            nameText
                .scaleEffect(lifted ? 1 : k, anchor: .topLeading)
                .offset(x: lifted ? n.minX : from.name.minX, y: lifted ? n.minY : from.name.minY)
                .allowsHitTesting(false)
        }
        // the overview is the row's own text block, scaled 1.25, so its line breaks never change
        if let o = to["overview"], let text = episode.overview, !text.isEmpty {
            Text(text).font(.system(size: 20)).foregroundStyle(V1.ink2)
                .lineLimit(closing ? 2 : 7)
                .frame(width: V1.card.width, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .scaleEffect(lifted ? 1.25 : 1, anchor: .topLeading)
                .offset(x: lifted ? o.minX : from.overview.minX, y: lifted ? o.minY : from.overview.minY)
                .allowsHitTesting(false)
        }
    }

    private var nameText: some View {
        Text(episode.name).font(.system(size: 54, weight: .bold)).foregroundStyle(V1.ink).lineLimit(1)
            .frame(maxWidth: 800, alignment: .leading).fixedSize()
    }

    // MARK: the rest, in the panel's layout; the lifted parts' targets are measured from it

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 60) {
                Color.clear.frame(width: Panel.still.width, height: Panel.still.height)
                VStack(alignment: .leading, spacing: 0) {
                    Text("SEASON \(episode.seasonNumber)  ·  EPISODE \(episode.episodeNumber)")
                        .font(.system(size: 22, weight: .bold)).tracking(1.3).foregroundStyle(tint)
                        .padding(.top, 6)
                        .pops(shown, start, at: 0.42)
                    nameText.hidden()
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { to["name"] = $0 }
                        .padding(.top, 10).padding(.bottom, 18)
                    if let text = episode.overview, !text.isEmpty {
                        // room for the lifted block exactly: the row's own 20 pt text at 520, measured, then x1.25
                        Color.clear.frame(width: 650, height: ovH * 1.25)
                            .overlay(alignment: .topLeading) {
                                Text(text).font(.system(size: 20)).lineLimit(7).frame(width: V1.card.width, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true).hidden()
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { ovH = $0 }
                            }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { to["overview"] = $0 }
                    }
                    meta.padding(.top, 26).pops(shown, start, at: 0.5)
                    ready.padding(.top, 22)
                    actions.padding(.top, 34).pops(shown, start, at: 0.66)
                }
                .frame(width: 800, alignment: .leading)
            }
            .focusSection()
            if let people = extras?.people, !people.isEmpty {
                Text("Cast and Crew").font(.system(size: 26, weight: .bold)).foregroundStyle(V1.ink)
                    .padding(.top, 54).padding(.bottom, 22)
                    .pops(shown, start, at: 0.82)
                cast(people)
            }
        }
        .padding(.leading, 120).padding(.top, 110)
        .frame(width: 1920, height: 1080, alignment: .topLeading)
    }

    /// The facts, each on its own with room round it: no separator dots.
    private var meta: some View {
        HStack(spacing: 40) {
            if !aired, let d = ReleaseStatus.day(episode.airDate) {
                Text(d.formatted(.dateTime.month(.wide).day().year())).foregroundStyle(tint)
            } else if let a = extras?.air, a.count >= 4 { Text(String(a.prefix(4))) }
            if let r = extras?.runtime ?? episode.runtime { Text("\(r) min") }
            if let v = extras?.vote, v > 0 { Label(String(format: "%.1f", v), systemImage: "star.fill").labelStyle(StarLabel()) }
            if let d = extras?.director { Text("Directed by \(d)").foregroundStyle(V1.ink3).lineLimit(1) }
        }
        .font(.system(size: 22, weight: .medium)).foregroundStyle(V1.ink2)
    }

    /// Ready-to-play quality chips: the qualities that are cached on Real-Debrid, best first.
    @ViewBuilder private var ready: some View {
        let cached = sources.rows.filter { $0.rdCached == true }
        let qualities = ["2160p", "1080p", "720p"].filter { q in cached.contains { ($0.quality ?? $0.name).contains(q) } }
        if !qualities.isEmpty {
            HStack(spacing: 12) {
                Text("READY TO PLAY").font(.system(size: 17, weight: .bold)).tracking(2).foregroundStyle(V1.ink3).padding(.trailing, 6)
                ForEach(Array(qualities.enumerated()), id: \.element) { i, q in
                    Text(q == "2160p" ? "4K" : q.replacingOccurrences(of: "p", with: ""))
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundStyle(i == 0 ? Color.black : V1.ink2)
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .background { if i == 0 { RoundedRectangle(cornerRadius: 7).fill(V1.ink) } else { RoundedRectangle(cornerRadius: 7).stroke(V1.ink.opacity(0.4), lineWidth: 1.5) } }
                }
            }
            // its own pop: the sources usually land after the rest, and it still bounces in
            .pops(shown, start, at: 0.58)
        } else if sources.loading {
            Text("Checking sources").font(.system(size: 20)).foregroundStyle(V1.ink3).pops(shown, start, at: 0.58)
        }
    }

    private var aired: Bool { (ReleaseStatus.day(episode.airDate) ?? .distantPast) <= Date() }

    private var actions: some View {
        HStack(spacing: 16) {
            Button(action: play) {
                Label("Play", systemImage: "play.fill").font(.system(size: 24, weight: .semibold)).keyInk()
                    .padding(.horizontal, 30).frame(height: 60)
            }
            .v1Key(primary: true, tint: tint, corner: 17)
            .focused(focus, equals: .dPlay)
            // not aired yet: grey, and focus skips it (v1.6 item 1)
            .disabled(!aired).opacity(aired ? 1 : 0.38)
            Button(action: allSources) {
                Label("Sources", systemImage: "list.bullet").font(.system(size: 24, weight: .semibold)).keyInk()
                    .padding(.horizontal, 28).frame(height: 60)
            }
            .v1Key(primary: false, tint: tint, corner: 17)
            .focused(focus, equals: .dSources)
        }
        // the system picks the label colour, dark on a focused key
        .focusSection()
    }

    /// One row: director, writer, main cast, then guest stars. The focused face lifts 1.1, turns round and its
    /// name turns gold. The row scrolls to keep it three in from the left, clipped at the panel edge.
    private func cast(_ people: [EpisodeExtras.Person]) -> some View {
        HStack(alignment: .top, spacing: 30) {
            ForEach(Array(people.enumerated()), id: \.element.id) { i, p in
                Button {} label: { Face(person: p, focused: focus.wrappedValue == .person(i), accent: tint) }
                    // the cast waits for the episode itself, then bounces in left to right
                    .pops(shown, start, at: 0.9 + 0.055 * Double(min(i, 10)), from: -26)
                    .buttonStyle(V1CardPress())
                    .focusEffectDisabled()
                    .focused(focus, equals: .person(i))
            }
        }
        .padding(.vertical, 14)
        .offset(x: -CGFloat(max(0, person - 3)) * 180)
        .animation(Panel.close, value: person)
        .fixedSize()
        .frame(width: 1680, alignment: .leading)
        .clipped()
        .focusSection()
        .onChange(of: focus.wrappedValue) { was, f in
            guard case .person(let i)? = f else { return }
            // coming down from the actions, the row starts at its beginning, not under the key
            if (was == .dPlay || was == .dSources), i != 0 { focus.wrappedValue = .person(0); person = 0; return }
            person = i
        }
    }
}

private struct Face: View {
    let person: EpisodeExtras.Person
    let focused: Bool
    var accent: Color = Theme.lamp
    var body: some View {
        VStack(spacing: 0) {
            Art(url: tmdbURL(person.photo, "w185"))
                .frame(width: 150, height: 150)
                .background(Color.white.opacity(0.06))
                .overlay { if person.photo == nil { Text(initials).font(.system(size: 40, weight: .semibold)).foregroundStyle(V1.ink3) } }
                .brightness(focused ? 0 : -0.18)
                .clipShape(RoundedRectangle(cornerRadius: focused ? 75 : 22, style: .continuous))
                .scaleEffect(focused ? 1.1 : 1)
                .shadow(color: .black.opacity(focused ? 0.55 : 0), radius: 18, y: 18)
                .animation(V1.spatial, value: focused)
                .padding(.bottom, 12)
            Text(person.name).font(.system(size: 19, weight: .semibold)).foregroundStyle(focused ? accent : V1.ink).lineLimit(1)
            Text(person.role).font(.system(size: 16)).foregroundStyle(V1.ink3).lineLimit(1).padding(.top, 3)
        }
        .frame(width: 150)
        .animation(V1.fade, value: focused)
    }
    private var initials: String { person.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined() }
}

private extension View {
    /// The rest arrives 0.22 s after the start, so it is all there when the movement stops; it leaves first.
    /// Pops in with a bounce at `at` seconds after the open, from a little smaller and offset, with a fade. A view
    /// that arrives late (the sources, the cast) waits out what is left of its delay, or pops at once if it has
    /// passed. It leaves at once, before the movement back.
    func pops(_ shown: Bool, _ start: Date, at: Double, from dx: CGFloat = 0) -> some View {
        modifier(PopIn(shown: shown, start: start, at: at, dx: dx))
    }

    func fades(_ shown: Bool) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 18)
            .animation(shown ? .easeOut(duration: 0.45).delay(0.22) : .easeOut(duration: 0.18), value: shown)
    }
}

// MARK: the rim

/// Gold dots every 20 px (13 in the board; fewer on the TV) along the panel's rounded outline, radius 2.4 (the field's size). They fly from the
/// matching point on the card's outline (k90/z0.66, staggered up to 0.3 s, nearest first) and ripple slowly.
/// On close they spring back to the card (k115/z0.85) and fade as they arrive.
final class RimDots {
    struct Dot { var u, x, y, vx, vy, hx, hy, tx, ty, delay: CGFloat }
    private var dots: [Dot] = []
    private var start = Date()
    private var closing = false
    private var last: Date?

    func open(card: CGRect) {
        let P = Panel.rect
        let per = 2 * (P.width + P.height - 4 * Panel.radius) + 2 * .pi * Panel.radius
        let n = Int(per / 20)
        let c = CGPoint(x: card.midX, y: card.midY)
        dots = (0..<n).map { i in
            let u = CGFloat(i) / CGFloat(n)
            let home = rrPoint(u, P, Panel.radius), from = rrPoint(u, card, 30)
            let dist = hypot(home.x - c.x, home.y - c.y)
            let ang = atan2(home.y - from.y, home.x - from.x) + CGFloat.random(in: -0.25...0.25), v0 = CGFloat.random(in: 380...600)
            return Dot(u: u, x: from.x, y: from.y, vx: cos(ang) * v0, vy: sin(ang) * v0, hx: home.x, hy: home.y, tx: home.x, ty: home.y,
                       delay: min(0.3, dist / 1900 * 0.3) + .random(in: 0...0.04))
        }
        start = Date(); closing = false
    }

    /// Turned round mid-close: every dot heads home again from where it is, with its speed.
    func reopen() {
        for i in dots.indices { dots[i].tx = dots[i].hx; dots[i].ty = dots[i].hy; dots[i].delay = 0 }
        start = Date(); closing = false
    }

    func close(card: CGRect) {
        for i in dots.indices {
            let p = rrPoint(dots[i].u, card, 30)
            dots[i].tx = p.x; dots[i].ty = p.y; dots[i].delay = .random(in: 0...0.08)
        }
        // the text leaves first
        start = Date().addingTimeInterval(0.12); closing = true
    }

    func draw(_ ctx: inout GraphicsContext, at now: Date) {
        let dt = CGFloat(min(1.0 / 30, last.map { now.timeIntervalSince($0) } ?? 1.0 / 60)); last = now
        let el = CGFloat(now.timeIntervalSince(start)), t = CGFloat(now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10000))
        let k: CGFloat = closing ? 115 : 90, z: CGFloat = closing ? 0.85 : 0.66, cd = 2 * z * sqrt(k), h = dt / 2
        var buckets = [Path](repeating: Path(), count: 17)
        for i in dots.indices {
            var p = dots[i]
            if el >= p.delay {
                for _ in 0..<2 {
                    p.vx += (-k * (p.x - p.tx) - cd * p.vx) * h; p.vy += (-k * (p.y - p.ty) - cd * p.vy) * h
                    p.x += p.vx * h; p.y += p.vy * h
                }
            } else if !closing { continue }
            dots[i] = p
            let togo = hypot(p.x - p.tx, p.y - p.ty), fly = min(1, togo / 60)
            let a = closing ? min(1, togo / 60) : 1
            if a < 0.03 { continue }
            let rip = pow(max(0, sin(p.u * .pi * 4 - t * 1.4)), 3)
            let b = min(1, (0.3 + 0.4 * rip) * (1 - fly * 0.5) + fly * 0.3) * a
            let q = Int((b * 16).rounded())
            guard q > 0 else { continue }
            buckets[q].addEllipse(in: CGRect(x: p.x - 2.4, y: p.y - 2.4, width: 4.8, height: 4.8))
        }
        for q in 1..<buckets.count { ctx.fill(buckets[q], with: .color(Theme.lamp.opacity(Double(q) / 16))) }
    }
}

private struct RimCanvas: View {
    let rim: RimDots
    var body: some View {
        TimelineView(.animation) { tl in
            Canvas(rendersAsynchronously: true) { ctx, _ in rim.draw(&ctx, at: tl.date) }
        }
        .frame(width: 1920, height: 1080)
        .allowsHitTesting(false)
    }
}

/// A point at fraction `u` along a rounded rect's outline, clockwise from the top-left straight.
func rrPoint(_ u: CGFloat, _ R: CGRect, _ r0: CGFloat) -> CGPoint {
    let r = min(r0, R.width / 2, R.height / 2)
    let w = R.width - 2 * r, hh = R.height - 2 * r, arc = .pi / 2 * r
    let per = 2 * (w + hh) + 4 * arc
    var d = (u.truncatingRemainder(dividingBy: 1)) * per
    func corner(_ cx: CGFloat, _ cy: CGFloat, _ a0: CGFloat) -> CGPoint {
        let a = a0 + d / r
        return CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
    }
    if d < w { return CGPoint(x: R.minX + r + d, y: R.minY) }; d -= w
    if d < arc { return corner(R.maxX - r, R.minY + r, -.pi / 2) }; d -= arc
    if d < hh { return CGPoint(x: R.maxX, y: R.minY + r + d) }; d -= hh
    if d < arc { return corner(R.maxX - r, R.maxY - r, 0) }; d -= arc
    if d < w { return CGPoint(x: R.maxX - r - d, y: R.maxY) }; d -= w
    if d < arc { return corner(R.minX + r, R.maxY - r, .pi / 2) }; d -= arc
    if d < hh { return CGPoint(x: R.minX, y: R.maxY - r - d) }; d -= hh
    return corner(R.minX + r, R.minY + r, .pi)
}

private struct PopIn: ViewModifier {
    let shown: Bool
    let start: Date
    let at: Double
    let dx: CGFloat
    @State private var on = false

    func body(content: Content) -> some View {
        content
            .opacity(on ? 1 : 0)
            .scaleEffect(on ? 1 : 0.86, anchor: .leading)
            .offset(x: on ? 0 : dx, y: on ? 0 : 14)
            .onAppear { go() }
            .onChange(of: shown) { go() }
    }

    private func go() {
        if shown {
            let wait = max(0, at - Date().timeIntervalSince(start))
            // one runloop later, so a view that has just appeared draws its hidden frame first
            DispatchQueue.main.async { withAnimation(.spring(response: 0.42, dampingFraction: 0.62).delay(wait)) { on = true } }
        } else {
            withAnimation(.smooth(duration: 0.14)) { on = false }
        }
    }
}

private struct StarLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) { configuration.icon.font(.system(size: 18)).foregroundStyle(V1.ink2); configuration.title }
    }
}
