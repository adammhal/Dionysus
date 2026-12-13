import SwiftUI
import QuartzCore

// The phone title page for a show, design language v1.2 (Adam approved R14, 2026-12-12) with the v1.3 buttons.
// Split screen: the show on top, the season picker below, one divider between them with three stops (full, mini,
// tuck). In full, a vertical drag turns the seasons on a drum through a focus line. One dot field runs under both.
// Everything runs on springs stepped every frame, so any drag or tap interrupts any motion from where it is.
// Reference: outputs/plans/dionysus/ui/lab/r14-phone-wheel/index.html.

private enum P {
    static let rowH: CGFloat = 268
    static let epW: CGFloat = 262          // card 250 + gap 12
    static let card = CGSize(width: 250, height: 141)
    static let inset: CGFloat = 28
    static let focusY: CGFloat = 150
    static let art: CGFloat = 470
    static let bodyTop: CGFloat = 300
    static let floor = Color(red: 13 / 255, green: 13 / 255, blue: 15 / 255)
}

/// The divider, the drum and the zoom, each a spring integrated every frame. Setting a value directly (a drag)
/// and then giving a target always continues from where it is, with its speed.
@MainActor
final class ShowPhysics: ObservableObject {
    enum Stop { case full, mini, tuck }
    @Published var y: CGFloat = 0
    @Published var off: CGFloat = 0
    @Published var zoom: CGFloat = 1
    @Published var wheel = false
    @Published var stop: Stop = .mini
    var h: CGFloat = 852
    var seasons = 1

    private var vy: CGFloat = 0, voff: CGFloat = 0, vzoom: CGFloat = 0
    private var ty: CGFloat?, toff: CGFloat?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0

    func at(_ s: Stop) -> CGFloat { s == .full ? 0 : s == .mini ? h - 236 : h - 64 }
    var focused: Int { max(0, min(seasons - 1, Int((off / P.rowH).rounded()))) }
    /// How far the picker is open, 0 at mini, 1 at full.
    var open: CGFloat { max(0, min(1, (at(.mini) - y) / max(1, at(.mini) - at(.full)))) }

    func hold() { ty = nil; toff = nil; vy = 0; voff = 0 }
    func snap(_ s: Stop, velocity v: CGFloat = 0) {
        stop = s
        if s != .full { toff = CGFloat(focused) * P.rowH; if wheel { wheel = false } }
        ty = at(s); vy = v; run()
    }
    func settleWheel(velocity v: CGFloat = 0, to index: Int? = nil) {
        let n = index ?? Int(((off + v * 0.22) / P.rowH).rounded())
        toff = CGFloat(max(0, min(seasons - 1, n))) * P.rowH; voff = v; run()
    }
    func setWheel(_ on: Bool) { if wheel != on { wheel = on; run() } }
    func place(y: CGFloat, off: CGFloat) { self.y = y; self.off = off; run() }

    private func run() {
        guard link == nil else { return }
        let l = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.tick(_:)))
        l.preferredFrameRateRange = .init(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l; last = 0
    }

    fileprivate func tick(_ l: CADisplayLink) {
        let dt = CGFloat(min(1.0 / 30, last == 0 ? 1.0 / 120 : l.timestamp - last)); last = l.timestamp
        var busy = false
        func step(_ x: inout CGFloat, _ v: inout CGFloat, to t: CGFloat, k: CGFloat, z: CGFloat) -> Bool {
            let c = 2 * z * sqrt(k)
            for _ in 0..<2 { v += (-k * (x - t) - c * v) * dt / 2; x += v * dt / 2 }
            if abs(x - t) < 0.3 && abs(v) < 4 { x = t; v = 0; return false }
            return true
        }
        if let t = ty { var yy = y; if step(&yy, &vy, to: t, k: 260, z: 0.78) { busy = true } else { ty = nil }; y = yy }
        if let t = toff {
            var o = off
            if step(&o, &voff, to: t, k: 170, z: 0.86) { busy = true } else { toff = nil; if wheel { wheel = false } }
            off = o
        }
        var zz = zoom
        if step(&zz, &vzoom, to: wheel ? 0.86 : 1, k: 220, z: 0.9) { busy = true }
        zoom = zz
        if !busy { link?.invalidate(); link = nil }
    }

    private final class Ticker: NSObject {
        weak var owner: ShowPhysics?
        init(_ o: ShowPhysics) { owner = o }
        @objc func tick(_ l: CADisplayLink) { MainActor.assumeIsolated { owner?.tick(l) } }
    }
}

@MainActor
final class ShowModel: ObservableObject {
    @Published var extras = MediaExtras()
    @Published var episodes: [Int: [Episode]] = [:]
    let item: MediaItem
    init(item: MediaItem) { self.item = item }

    var seasons: [MediaExtras.Season] { extras.seasons.filter { $0.number > 0 } }

    func load() async {
        extras = await MediaDetailsService.shared.extras(for: item)
        await withTaskGroup(of: (Int, [Episode]?).self) { g in
            for s in seasons {
                g.addTask { (s.number, try? await APIService.shared.fetchSeasonDetails(tvShowId: self.item.id, seasonNumber: s.number).episodes) }
            }
            for await (n, eps) in g { if let eps { episodes[n] = eps } }
        }
    }
}

struct ShowScreen: View {
    @EnvironmentObject var state: AppState
    @StateObject private var model: ShowModel
    @StateObject private var ph = ShowPhysics()
    @StateObject private var trakt = TraktService.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inSidePanel) private var inPanel
    @State private var stage = FieldStage()
    @State private var spot: [Int: Int] = [:]
    @State private var tint = Theme.lamp
    @State private var drag: DragState?
    @State private var placed = false
    @State private var pointerEnd: Task<Void, Never>?
    /// The show body's height now, and at rest (3-line overview), which anchors it above the divider.
    @State private var bodyH: CGFloat = 220
    @State private var restH: CGFloat = 220
    @State private var moreH: CGFloat = 140
    @State private var shortOvH: CGFloat = 60
    @State private var fullOvH: CGFloat = 60
    /// A vertical drag owns the gesture: the episode rows hold still and keep their episode.
    @State private var vLock = false
    @State private var spotAtDrag: [Int: Int] = [:]

    struct DragState { var y: CGFloat; var off: CGFloat; var list: Bool; var axis: Axis? }

    init(item: MediaItem) { _model = StateObject(wrappedValue: ShowModel(item: item)) }

    /// The status bar and Dynamic Island, from the window (this view ignores the safe area).
    static var statusInset: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.top ?? 59
    }

    /// 0 at the middle stop, 1 tucked: the long overview and the cast follow the divider itself, so a slow drag
    /// back up folds them away as it goes instead of the picker sliding over them.
    private var tuckedness: CGFloat {
        let m = ph.at(.mini), t = ph.at(.tuck)
        return max(0, min(1, (ph.y - m) / max(1, t - m)))
    }

    var body: some View {
        GeometryReader { g in
            let safe = Self.statusInset
            let tucked = tuckedness
            let lift = tucked * max(0, bodyTop + bodyH + 26 + moreH - (ph.at(.tuck) - 10))
            let showY = min(0, ph.y - ph.at(.mini)) - lift
            ZStack(alignment: .topLeading) {
                P.floor
                art(width: g.size.width, height: bodyTop + 170).offset(y: showY)
                showPane(width: g.size.width, safe: safe, tucked: tucked).offset(y: showY)
                more(tucked).offset(y: showY + bodyTop + bodyH + 26).allowsHitTesting(tucked > 0.9)
                // the picker pane is solid floor: it slides over the show's words, never through them
                P.floor.frame(width: g.size.width, height: g.size.height + 60).offset(y: ph.y)
                // one field over both panes, under all the words (it clears beneath them)
                DotFieldView(stage: stage, spacing: 22, clearReach: 10, clearFloor: 0, reach: 34)
                picker(size: g.size, safe: safe)
                    .offset(y: ph.y)
            }
            .coordinateSpace(name: "stage")
            .onAppear { layout(g.size) }
            .onChange(of: g.size) { _, s in layout(s) }
        }
        .ignoresSafeArea()
        .background(P.floor)
        .toolbar(.hidden, for: .navigationBar)
        // the picker owns the bottom of the screen; the tab bar steps out while a show is open
        .toolbar(.hidden, for: .tabBar)
        .overlay(alignment: .topLeading) {
            Button { if inPanel { withAnimation(Theme.morph) { state.side = nil } } else { dismiss() } } label: {
                GlassCircle(systemName: inPanel ? "xmark" : "chevron.left", size: 44)
            }
            .buttonStyle(.plain).padding(.leading, 16).padding(.top, 4)
            .opacity(ph.y < 80 ? 0 : 1)
        }
        .sensoryFeedback(.selection, trigger: ph.focused)
        .sensoryFeedback(.selection, trigger: spot)
        .task {
            stage.settled = true
            await model.load()
            ph.seasons = max(1, model.seasons.count)
            let (s, e) = resume
            if let i = model.seasons.firstIndex(where: { $0.number == s }) { ph.place(y: ph.at(.mini), off: CGFloat(i) * P.rowH) }
            spot[s] = e
            placed = true
        }
        .task(id: model.item.key) {
            let c = await ArtColour.of(model.item.backdropPath ?? model.item.posterPath)
            withAnimation(.smooth(duration: 0.6)) { tint = c }
        }
        .onChange(of: ph.wheel) { _, _ in focusCard() }
        .onChange(of: ph.focused) { _, _ in focusCard() }
        .onChange(of: ph.stop) { _, _ in focusCard() }
    }

    private func layout(_ s: CGSize) {
        ph.h = s.height
        if !placed { ph.place(y: ph.at(.mini), off: ph.off) } else { ph.snap(ph.stop) }
    }

    /// Until watch state syncs from the server: the first episode Trakt has not seen, else S1 E1.
    private var resume: (Int, Int) {
        for s in model.seasons {
            for (i, e) in (model.episodes[s.number] ?? []).enumerated()
            where !trakt.watchedEpisodeIDs.contains("\(model.item.id)-\(s.number)-\(e.episodeNumber)") { return (s.number, i) }
        }
        return (model.seasons.first?.number ?? 1, 0)
    }

    // MARK: the show

    /// The show's words sit just above the divider's middle stop on any phone, so there is no gap above the picker.
    private var bodyTop: CGFloat { max(P.bodyTop * 0.6, ph.at(.mini) - restH - 30) }

    private func art(width: CGFloat, height: CGFloat) -> some View {
        ArtFill(url: tmdbURL(model.item.backdropPath, "w1280"), height: height)
            .frame(width: width, height: height).clipped()
            .overlay {
                LinearGradient(stops: [.init(color: P.floor.opacity(0.15), location: 0), .init(color: P.floor.opacity(0.1), location: 0.4),
                                       .init(color: P.floor.opacity(0.85), location: 0.8), .init(color: P.floor, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] in stage.quiet = $0 }
    }

    private func showPane(width: CGFloat, safe: CGFloat, tucked: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LogoImage(item: model.item, maxWidth: 230, maxHeight: 96, alignment: .leading)
                .padding(.bottom, 16)
                .clears("logo", stage)
            Text(meta).font(.system(size: 14, weight: .medium)).foregroundStyle(V12.ink2)
                .padding(.bottom, 10)
                .clears("meta", stage)
            overview(tucked)
                .clears("overview", stage)
            actions.padding(.top, 18).clears("actions", stage)
        }
        .padding(.horizontal, 22)
        .frame(width: width, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
            bodyH = h
            if tuckedness < 0.01 { restH = h }
        }
        .offset(y: bodyTop)
        .contentShape(Rectangle())
        .onTapGesture { if ph.stop == .tuck { ph.snap(.mini) } }
    }

    /// The overview opens with the divider: its height runs from three lines to the whole text as the divider
    /// moves, so the buttons under it glide instead of jumping. Near closed, the three-line version (with its
    /// ellipsis) takes over.
    private func overview(_ tucked: CGFloat) -> some View {
        let text = Text(model.item.underlyingMedia.overview).font(.system(size: 15)).lineSpacing(3).foregroundStyle(V12.ink2)
        let e = tucked * tucked * (3 - 2 * tucked)
        let h = shortOvH + (fullOvH - shortOvH) * e
        let closed = Double(max(0, min(1, 1 - tucked / 0.12)))
        return ZStack(alignment: .topLeading) {
            text.lineLimit(20).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullOvH = $0 }
                .opacity(1 - closed)
            text.lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shortOvH = $0 }
                .opacity(closed)
        }
        .frame(height: max(shortOvH, h), alignment: .top)
        .clipped()
    }

    private var meta: String {
        var bits = [model.item.year, model.item.vote > 0 ? "★ \(String(format: "%.1f", model.item.vote))" : ""]
        if !model.seasons.isEmpty { bits.append("\(model.seasons.count) Season\(model.seasons.count == 1 ? "" : "s")") }
        if !model.extras.genres.isEmpty { bits.append(model.extras.genres.prefix(2).joined(separator: ", ")) }
        return bits.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// v1.3: Resume in clear glass tinted with the art colour, and the Sources key in clear glass.
    private var actions: some View {
        let (s, i) = resume
        let ep = model.episodes[s]?[safeAt: i]
        return HStack(spacing: 10) {
            Button { openSources(season: s, episode: ep?.episodeNumber ?? i + 1) } label: {
                Label(i == 0 && s == (model.seasons.first?.number ?? 1) ? "Play" : "Resume S\(s) · E\(ep?.episodeNumber ?? i + 1)", systemImage: "play.fill")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .glassEffect(.clear.tint(tint.opacity(0.42)).interactive(), in: .rect(cornerRadius: 14))
            Button { openSources(season: s, episode: nil) } label: {
                Image(systemName: "list.bullet").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 50, height: 50).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .glassEffect(.clear.interactive(), in: .rect(cornerRadius: 14))
        }
    }

    private func openSources(season: Int?, episode: Int?) {
        state.sources = .init(item: model.item, season: season, episode: episode, from: .zero, onGot: {}, fromCard: true)
    }

    /// Tucked: the full overview above, and the Cast and Crew row.
    private func more(_ tucked: CGFloat) -> some View {
        let on = tucked > 0.7
        return moreBody(on).opacity(Double(min(1, tucked * 1.6)))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { moreH = $0 }
    }

    private func moreBody(_ on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cast and Crew").font(.system(size: 15, weight: .bold)).foregroundStyle(V12.ink)
                .popIn(on, delay: 0.12)
                .clears("cast", stage, on: on)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(model.extras.cast.prefix(20).enumerated()), id: \.element.id) { i, c in
                        VStack(spacing: 6) {
                            Pic(url: tmdbURL(c.profilePath, "w185"), fill: Color.white.opacity(0.06))
                                .frame(width: 76, height: 76).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            Text(c.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(V12.ink).lineLimit(1)
                        }
                        .frame(width: 76)
                        // each face bounces in, left to right, once the description has opened
                        .popIn(on, delay: 0.18 + 0.045 * Double(min(i, 8)), dx: -14)
                    }
                }
                .padding(.horizontal, 22)
            }
            .scrollIndicators(.hidden)
            .padding(.horizontal, -22)
        }
        .padding(.horizontal, 22)
    }

    // MARK: the picker

    private func picker(size: CGSize, safe: CGFloat) -> some View {
        let open = ph.open, ease = open * open * (3 - 2 * open)
        let clear = max(0, safe - ph.y)   // at the top, the picker keeps clear of the status bar
        let line = 24 + (P.focusY - 24) * min(1, ph.off / P.rowH)
        let fy = 6 + (line - 6) * ease
        return ZStack(alignment: .top) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(model.seasons.enumerated()), id: \.element.id) { i, s in
                    seasonRow(s, index: i, ease: ease, width: size.width)
                }
            }
            .scaleEffect(ph.zoom, anchor: UnitPoint(x: 0.5, y: P.focusY / max(1, size.height)))
            .offset(y: 34 + clear + fy)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            // edge to edge: the season above slides under the status bar through a fade
            .mask {
                // it ends just above the season in focus, so the fade never dims the row you are on
                let fade = clear / max(1, safe) * min(124, 34 + clear + fy - 8)
                LinearGradient(stops: [.init(color: .black.opacity(0.04), location: 0),
                                       .init(color: .black.opacity(0.18), location: fade * 0.45 / size.height),
                                       .init(color: .black, location: max(0.0001, fade / size.height))],
                               startPoint: .top, endPoint: .bottom)
            }
            Capsule().fill(V12.ink.opacity(0.3)).frame(width: 40, height: 5)
                .frame(maxWidth: .infinity).frame(height: 44, alignment: .top).padding(.top, 9)
                .contentShape(Rectangle())
                .offset(y: clear)
                .onTapGesture { ph.snap(ph.stop == .mini ? .full : .mini) }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .contentShape(Rectangle())
        .simultaneousGesture(dragGesture(safe: safe))
    }

    /// A drag locks to one axis. Horizontal belongs to the episode rows. Vertical moves the divider, or in full
    /// turns the drum; pulled down past Season 1, the rest of the drag moves the divider.
    private func dragGesture(safe: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("stage"))
            .onChanged { v in
                if drag == nil {
                    drag = DragState(y: ph.y, off: ph.off, list: ph.stop == .full && v.startLocation.y > ph.y + 44 + max(0, safe - ph.y), axis: nil)
                    ph.hold()
                }
                guard var d = drag else { return }
                if d.axis == nil {
                    d.axis = abs(v.translation.height) > abs(v.translation.width) ? .vertical : .horizontal; drag = d
                    if d.axis == .vertical { spotAtDrag = spot; vLock = true }
                }
                stage.pointer = v.location
                guard d.axis == .vertical else { return }
                let dy = v.translation.height
                if d.list {
                    var o = d.off - dy * 1.15
                    if o < 0 && d.off <= P.rowH * 0.02 {
                        ph.setWheel(false); ph.place(y: ph.at(.full) + (-o) / 1.15, off: 0)
                    } else {
                        let m = CGFloat(max(0, model.seasons.count - 1)) * P.rowH
                        if o < 0 { o *= 0.3 }; if o > m { o = m + (o - m) * 0.3 }
                        ph.setWheel(true); ph.place(y: ph.at(.full), off: o)
                    }
                } else {
                    var y = d.y + dy
                    let lo = ph.at(.full), hi = ph.at(.tuck)
                    if y < lo { y = lo - (lo - y) * 0.25 }; if y > hi { y = hi + (y - hi) * 0.25 }
                    ph.place(y: y, off: ph.off)
                }
            }
            .onEnded { v in
                let d = drag; drag = nil
                if vLock {
                    vLock = false
                    // a vertical drag never moves an episode row, even by the few points before it locked
                    if spot != spotAtDrag { spot = spotAtDrag }
                }
                pointerEnd?.cancel()
                pointerEnd = Task { try? await Task.sleep(for: .milliseconds(900)); if !Task.isCancelled { stage.pointer = nil } }
                guard let d, d.axis == .vertical else { return }
                let vy = v.velocity.height
                if d.list && ph.y < ph.at(.full) + 1 { ph.settleWheel(velocity: -vy * 1.15); return }
                // where it would come to rest, by its speed, picks the stop; never full to tuck in one flick
                let proj = ph.y + vy * 0.18
                var best = [ShowPhysics.Stop.full, .mini, .tuck].min { abs(ph.at($0) - proj) < abs(ph.at($1) - proj) } ?? .mini
                if ph.stop == .full && best == .tuck { best = .mini }
                if ph.stop == .tuck && best == .full { best = .mini }
                ph.snap(best, velocity: vy)
            }
    }

    /// One season on the drum: bent away, shrunk and dimmed with its distance from the focus line; opening the
    /// picker turns the others in from ±75°.
    private func seasonRow(_ s: MediaExtras.Season, index i: Int, ease: CGFloat, width: CGFloat) -> some View {
        let u = (CGFloat(i) * P.rowH - ph.off) / P.rowH, a = abs(u)
        let y = (u < 0 ? -1 : 1) * P.rowH * (a < 1 ? a : 1 + (a - 1) * 0.82)
        let rot = -u * 14 - (1 - ease) * (u < 0 ? -1 : u > 0 ? 1 : 0) * 75
        let sc = 1 - 0.09 * min(2, a)
        var op = (1 - 0.34 * min(2, a)) * (a < 0.5 ? 1 : ease)
        // far rows fade out over the last stretch instead of vanishing, so seasons roll in and out
        if a > 2 { op *= max(0, 1 - (a - 2) / 0.6) }
        let here = i == ph.focused
        return SeasonRow(season: s, episodes: model.episodes[s.number] ?? [], fallback: model.item.backdropPath,
                         wheel: ph.wheel, here: here, visible: op > 0.08, locked: vLock, stage: stage, spot: spotBinding(s.number),
                         tap: { e in
                             if ph.stop == .full && !here { ph.setWheel(true); ph.settleWheel(to: i); return }
                             openSources(season: s.number, episode: e.episodeNumber)
                         })
            .frame(width: width, alignment: .topLeading)
            .rotation3DEffect(.degrees(Double(rot)), axis: (x: 1, y: 0, z: 0), anchor: UnitPoint(x: 0.5, y: 0.4), perspective: 0.45)
            .scaleEffect(sc)
            .opacity(Double(max(0, op)))
            .offset(y: y)
            .zIndex(Double(10 - a.rounded()))
            .allowsHitTesting(op > 0.3)
    }

    private func spotBinding(_ n: Int) -> Binding<Int?> {
        Binding(get: { spot[n] ?? 0 }, set: { spot[n] = $0 })
    }

    /// The dots part round the focused episode, only while the wheel is still.
    private func focusCard() {
        guard ph.stop != .tuck, !ph.wheel, let s = model.seasons[safeAt: ph.focused] else { stage.focused = nil; return }
        stage.focused = "\(s.number)-\(spot[s.number] ?? 0)"
    }
}

private enum V12 {
    static let ink = Color(red: 242 / 255, green: 239 / 255, blue: 234 / 255)
    static let ink2 = ink.opacity(0.62)
    static let ink3 = ink.opacity(0.38)
}

/// One season: the header over the row, or while the wheel turns a "SEASON / n" tag with its poster beside it and the
/// row moved 78 right. In the row, the episode on the snap line is whole and its neighbours step back.
private struct SeasonRow: View {
    let season: MediaExtras.Season
    let episodes: [Episode]
    let fallback: String?
    let wheel: Bool
    let here: Bool
    let visible: Bool
    let locked: Bool
    let stage: FieldStage
    @Binding var spot: Int?
    let tap: (Episode) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .opacity(wheel ? 0 : 1).offset(y: wheel ? 16 : 0)
                    .animation(.spring(response: 0.45, dampingFraction: 0.74), value: wheel)
                row
                    .offset(x: wheel ? 78 : 0)
                    .animation(.spring(response: 0.5, dampingFraction: 0.74), value: wheel)
            }
            tag
                .opacity(wheel ? 1 : 0)
                .scaleEffect(wheel ? 1 : 0.8, anchor: .topLeading)
                .offset(x: P.inset, y: wheel ? 42 : -6)
                .animation(.spring(response: 0.5, dampingFraction: 0.74).delay(wheel ? 0.05 : 0), value: wheel)
                .allowsHitTesting(false)
        }
    }

    private var poster: some View {
        Pic(url: tmdbURL(season.posterPath, "w185"), fill: Color.white.opacity(0.06))
    }

    private var header: some View {
        HStack(spacing: 10) {
            poster.frame(width: 20, height: 30).clipShape(RoundedRectangle(cornerRadius: 4))
            Text("Season \(season.number)").font(.system(size: 18, weight: .bold)).foregroundStyle(V12.ink)
                .clears("hd\(season.number)", stage, on: visible && !wheel)
            Text("\(episodes.isEmpty ? season.episodeCount : episodes.count) episodes").font(.system(size: 13)).foregroundStyle(V12.ink3)
                .clears("sub\(season.number)", stage, on: visible && !wheel)
        }
        .padding(.leading, P.inset).frame(height: 30)
    }

    private var tag: some View {
        VStack(alignment: .leading, spacing: 2) {
            poster.frame(width: 40, height: 60).clipShape(RoundedRectangle(cornerRadius: 6)).shadow(color: .black.opacity(0.5), radius: 8, y: 6)
                .padding(.bottom, 8)
            Text("SEASON").font(.system(size: 10, weight: .bold)).tracking(1.4).foregroundStyle(V12.ink3)
            Text("\(season.number)").font(.system(size: 34, weight: .heavy)).foregroundStyle(V12.ink)
        }
        .clears("tag\(season.number)", stage, on: visible && wheel)
        .frame(width: 70, height: P.card.height, alignment: .leading)
    }

    private var row: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(Array(episodes.enumerated()), id: \.element.id) { i, e in
                    EpisodeCell(episode: e, fallback: fallback, season: season.number, index: i, here: here, wheel: wheel,
                                // the episodes behind hide while the wheel turns, and so does their clearing
                                visible: visible && abs(i - (spot ?? 0)) <= 2 && !(wheel && i < (spot ?? 0)), stage: stage)
                        .onTapGesture { tap(e) }
                        .id(i)
                }
            }
            .scrollTargetLayout()
            .padding(.top, 12).padding(.bottom, 4)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $spot, anchor: .leading)
        .scrollDisabled(locked)
        .contentMargins(.leading, P.inset, for: .scrollContent)
        .contentMargins(.trailing, 22, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

private struct EpisodeCell: View {
    let episode: Episode
    let fallback: String?
    let season: Int
    let index: Int
    let here: Bool
    let wheel: Bool
    let visible: Bool
    let stage: FieldStage

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Pic(url: tmdbURL(episode.stillPath ?? fallback, "w500"), fill: Color(white: 0.09))
                .frame(width: P.card.width, height: P.card.height)
                .overlay(alignment: .bottomLeading) {
                    Text("E\(episode.episodeNumber)").font(.system(size: 12, weight: .heavy)).foregroundStyle(V12.ink)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8)).padding(10)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] in stage.frames["\(season)-\(index)"] = $0 }
            Text(episode.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(V12.ink).lineLimit(1)
                .clears("n\(season)-\(index)", stage, on: visible)
                .padding(.top, 9)
            Text(episode.overview ?? "").font(.system(size: 12)).foregroundStyle(V12.ink3).lineLimit(2)
                .clears("o\(season)-\(index)", stage, on: visible)
                .padding(.top, 3)
        }
        .frame(width: P.card.width, alignment: .leading)
        .contentShape(Rectangle())
        // the one on the snap line is whole; neighbours scale to 0.93 and fade to 0.58, the one behind from its right
        // edge, and while the wheel turns the one behind hides
        .visualEffect { [wheel] c, proxy in
            let x = proxy.frame(in: .scrollView(axis: .horizontal)).minX - P.inset
            let u = min(1, abs(x) / P.epW)
            return c.scaleEffect(1 - 0.07 * u, anchor: x < 0 ? .trailing : .leading)
                .opacity(x < -P.epW / 2 && wheel ? 0 : 1 - 0.42 * u)
        }
    }
}

private extension View {
    /// Registers this text's rect, padded 7 pt, so the field clears the dots under it.
    func clears(_ key: String, _ stage: FieldStage, on: Bool = true) -> some View {
        onGeometryChange(for: CGRect?.self) { on ? $0.frame(in: .named("stage")).insetBy(dx: -7, dy: -7) : nil } action: { r in
            stage.text[key] = r
        }
    }

    /// Bounces in after `delay` when `on`, from a little smaller and offset, with a fade; leaves at once.
    func popIn(_ on: Bool, delay: Double, dx: CGFloat = 0) -> some View {
        opacity(on ? 1 : 0)
            .scaleEffect(on ? 1 : 0.86, anchor: .leading)
            .offset(x: on ? 0 : dx, y: on ? 0 : 10)
            .animation(on ? .spring(response: 0.42, dampingFraction: 0.62).delay(delay) : .smooth(duration: 0.14), value: on)
    }
}

/// A cached image that fills its frame, with a plain fill until it loads.
private struct Pic: View {
    let url: URL?
    let fill: Color
    var body: some View {
        CachedAsyncImage(url: url) { phase in
            if case .success(let img) = phase { img.resizable().scaledToFill() } else { fill }
        }
    }
}

private extension Array {
    subscript(safeAt i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
