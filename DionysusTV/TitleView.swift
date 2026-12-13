import SwiftUI

// Title detail, design language v1 section 3 (locked 2026-12-12). The title is its own screen; pressing down
// hands off to the seasons, a flat stacked wheel of episode rows with peek on. The living dot field runs behind,
// pushed by whatever has focus, and clears under text once things settle.

enum V1 {
    static let page = Color(red: 13 / 255, green: 13 / 255, blue: 15 / 255)
    static let ink = Color(red: 242 / 255, green: 239 / 255, blue: 234 / 255)
    static let ink2 = ink.opacity(0.62)
    static let ink3 = ink.opacity(0.38)
    /// Spatial moves: a small overshoot (Material 3 Expressive "spatial"). Opacity and colour use `fade`.
    static let spatial = Animation.timingCurve(0.34, 1.28, 0.64, 1, duration: 0.65)
    static let fade = Animation.easeOut(duration: 0.3)
    static let margin: CGFloat = 110
    static let card = CGSize(width: 520, height: 292)
    static let gap: CGFloat = 40
    static let rowHeight: CGFloat = 470
}

@MainActor
final class TitleModel: ObservableObject {
    @Published var seasons: [SeasonSummary] = []
    @Published var episodes: [Int: [Episode]] = [:]
    let item: MediaItem
    init(item: MediaItem) { self.item = item }

    func load() async {
        guard case .tvShow = item, let d = try? await APIService.shared.fetchTVShowDetails(id: item.id) else { return }
        seasons = d.seasons.filter { $0.seasonNumber > 0 }
        // every season up front, so a peek never shows an empty row
        await withTaskGroup(of: Void.self) { g in for s in seasons { g.addTask { await self.episodes(for: s.seasonNumber) } } }
    }

    /// Loaded on demand, for the season in focus and its neighbours.
    func episodes(for season: Int) async {
        guard episodes[season] == nil else { return }
        do {
            let s = try await APIService.shared.fetchSeasonDetails(tvShowId: item.id, seasonNumber: season)
            withAnimation(V1.fade) { episodes[season] = s.episodes }
        } catch {
            print("[Title] season \(season) failed: \(error)")
        }
    }
}

struct TitleView: View {
    enum Spot: Hashable { case resume, episodes, card(season: Int, episode: Int) }

    @StateObject private var model: TitleModel
    @EnvironmentObject private var router: TVRouter
    @FocusState private var focus: Spot?
    @State private var frames: [Spot: CGRect] = [:]
    @State private var text: [String: CGRect] = [:]
    @State private var season = 1
    /// Each season keeps the episode it was left on.
    @State private var spot: [Int: Int] = [:]
    @State private var turning = false
    @State private var settled = false
    @State private var rest: Task<Void, Never>?
    @Namespace private var rows

    init(item: MediaItem) { _model = StateObject(wrappedValue: TitleModel(item: item)) }

    /// DEBUG: the wheel is on screen before focus moves, so a programmatic focus can reach a card.
    @State private var showSeasons = false
    private var inSeasons: Bool { if case .card = focus { return true }; return showSeasons }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                V1.page.ignoresSafeArea()
                art(g.size).opacity(inSeasons ? 0.0 : 1).animation(V1.fade, value: inSeasons)
                DotFieldView(focus: focus.flatMap { frames[$0] }, clear: Array(text.values), settled: settled)
                VStack(alignment: .leading, spacing: 0) {
                    header.frame(height: g.size.height, alignment: .bottomLeading)
                    wheel(g.size)
                }
                .offset(y: inSeasons ? -g.size.height + 120 : 0)
                .animation(V1.spatial, value: inSeasons)
            }
            .coordinateSpace(name: "stage")
        }
        .ignoresSafeArea()
        .toolbar(.hidden, for: .tabBar)
        .task {
            await model.load()
            #if DEBUG
            // -seasons <season> <episode>: land in the wheel at launch, for the simulator
            let a = ProcessInfo.processInfo.arguments
            if let i = a.firstIndex(of: "-seasons"), i + 2 < a.count, let sn = Int(a[i + 1]), let ep = Int(a[i + 2]) {
                await model.episodes(for: sn)
                showSeasons = true
                withAnimation(V1.spatial) { season = sn }
                try? await Task.sleep(for: .milliseconds(1200))
                focus = .card(season: sn, episode: ep)
            }
            #endif
        }
        .onChange(of: focus) { _, f in moved(f) }
    }

    // MARK: the title

    private func art(_ size: CGSize) -> some View {
        GeometryReader { g in
            ZStack {
                if let path = model.item.backdropPath ?? model.item.posterPath {
                    Art(url: tmdbURL(path, "original"))
                        .frame(width: g.size.width, height: g.size.height).clipped()
                }
                LinearGradient(stops: [.init(color: V1.page.opacity(0.95), location: 0), .init(color: V1.page.opacity(0.4), location: 0.45), .init(color: .clear, location: 0.75)],
                               startPoint: .leading, endPoint: .trailing)
                LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: V1.page, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .frame(width: size.width, height: size.height)
        .ignoresSafeArea()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 22) {
            TitleMark(item: model.item, maxWidth: 720, maxHeight: 220)
            Text(model.item.meta).font(.system(size: 26, weight: .medium)).foregroundStyle(V1.ink2)
            Text(model.item.underlyingMedia.overview).font(.system(size: 26)).foregroundStyle(V1.ink2).lineLimit(3)
                .frame(maxWidth: 900, alignment: .leading)
            HStack(spacing: 26) {
                Button { play(season: resumeSeason, episode: spot[resumeSeason] ?? 0) } label: {
                    Label(resumeLabel, systemImage: "play.fill")
                }
                .buttonStyle(V1ActionStyle(primary: true))
                .focused($focus, equals: .resume)
                if model.item.isShow {
                    Button { focus = .card(season: resumeSeason, episode: spot[resumeSeason] ?? 0) } label: { Text("Episodes") }
                        .buttonStyle(V1ActionStyle())
                        .focused($focus, equals: .episodes)
                }
            }
            .padding(.top, 8)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { text["header"] = inSeasons ? nil : $0 }
        .padding(.leading, V1.margin).padding(.bottom, 120)
        .focusSection()
        .defaultFocus($focus, .resume)
    }

    /// Until watch state syncs from the server, resume is the first episode of the first season.
    private var resumeSeason: Int { model.seasons.first?.seasonNumber ?? 1 }
    private var resumeLabel: String {
        guard model.item.isShow else { return "Play" }
        return "Play  S\(resumeSeason) E\((spot[resumeSeason] ?? 0) + 1)"
    }

    // MARK: the wheel

    private func wheel(_ size: CGSize) -> some View {
        let index = CGFloat(model.seasons.firstIndex { $0.seasonNumber == season } ?? 0)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(model.seasons) { s in
                let here = s.seasonNumber == season
                row(s.seasonNumber, focusedSeason: here)
                    .frame(height: V1.rowHeight, alignment: .topLeading)
                    // peek: the rows above and below, darkened 50%, at about 85%
                    .opacity(here ? 1 : 0.85)
                    .overlay { if !here { V1.page.opacity(0.5).allowsHitTesting(false) } }
                    .animation(V1.fade, value: here)
            }
        }
        // the season in focus sits in the middle of the screen; while the wheel turns everything shrinks together
        .offset(y: size.height / 2 - V1.rowHeight * 0.42 - index * V1.rowHeight - 120)
        .scaleEffect(turning ? 0.6 : 1, anchor: UnitPoint(x: 0.05, y: (index + 0.4) / CGFloat(max(1, model.seasons.count))))
        .animation(V1.spatial, value: index)
        .animation(V1.spatial, value: turning)
    }

    private func row(_ n: Int, focusedSeason: Bool) -> some View {
        let eps = model.episodes[n] ?? []
        return VStack(alignment: .leading, spacing: 18) {
            Text("Season \(n)").font(.system(size: 34, weight: .bold)).foregroundStyle(V1.ink)
                .scaleEffect(focusedSeason ? 1.3 : 1, anchor: .bottomLeading)
                .padding(.leading, V1.margin)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { text["season\(n)"] = focusedSeason ? $0 : nil }
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    // not lazy: the wheel is laid out off screen and moved in with an offset, and a lazy stack
                    // there never builds its cards (a season is at most about 25 episodes)
                    HStack(alignment: .top, spacing: V1.gap) {
                        ForEach(Array(eps.enumerated()), id: \.element.id) { i, ep in
                            V1EpisodeCard(episode: ep, fallback: model.item.backdropPath, focused: focus == .card(season: n, episode: i)) {
                                play(season: n, episode: i)
                            }
                            .focused($focus, equals: .card(season: n, episode: i))
                            .prefersDefaultFocus(i == (spot[n] ?? 0), in: rows)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { frames[.card(season: n, episode: i)] = $0 }
                            .id(i)
                        }
                        if eps.isEmpty {
                            ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.05)).frame(width: V1.card.width, height: V1.card.height) }
                        }
                    }
                    .padding(.vertical, 30)
                }
                .scrollClipDisabled()
                // the focused episode at the left margin, a sliver of the previous one showing
                .contentMargins(.leading, V1.margin, for: .scrollContent)
                .onChange(of: spot[n]) { _, i in
                    if let i { withAnimation(V1.spatial) { reader.scrollTo(i, anchor: UnitPoint(x: 0.02, y: 0.5)) } }
                }
            }
        }
        .focusSection()
        .focusScope(rows)
        .task(id: focusedSeason) { if focusedSeason { await model.episodes(for: n) } }
    }

    // MARK: focus

    private func moved(_ f: Spot?) {
        guard case .card(let s, let e)? = f else { settle(); return }
        spot[s] = e
        if s != season {
            withAnimation(V1.spatial) { season = s; turning = true }
            // neighbours load ahead, so a peek never shows an empty row
            Task { for n in [s - 1, s + 1] where model.seasons.contains(where: { $0.seasonNumber == n }) { await model.episodes(for: n) } }
        }
        settle()
    }

    /// About 700 ms of rest springs the wheel back and lets the field clear under the text.
    private func settle() {
        settled = false
        rest?.cancel()
        rest = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            withAnimation(V1.spatial) { turning = false }
            settled = true
        }
    }

    private func play(season: Int, episode: Int) {
        // the player comes with its own design round; until then a click opens the episode's sources
        if model.item.isShow {
            let ep = model.episodes[season]?[safe: episode]
            router.openSources = SourcesRequest(item: model.item, season: season, episode: ep?.episodeNumber ?? episode + 1)
        } else {
            router.openSources = SourcesRequest(item: model.item, season: nil, episode: nil)
        }
    }
}

/// An episode card, design language v1 3.6: focus scales it 1.07 and rounds it from 16 to 30, full brightness;
/// unfocused cards sit at 55%. The name and the overview show under the focused card.
struct V1EpisodeCard: View {
    let episode: Episode
    let fallback: String?
    let focused: Bool
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button(action: action) {
                Art(url: tmdbURL(episode.stillPath ?? fallback, "w780"))
                    .frame(width: V1.card.width, height: V1.card.height)
                    .background(Color.white.opacity(0.05))
                    .overlay(alignment: .bottomLeading) {
                        Text("E\(episode.episodeNumber)").font(.system(size: 22, weight: .heavy)).foregroundStyle(V1.ink)
                            .padding(.horizontal, 12).frame(height: 36).background(.black.opacity(0.5), in: Capsule()).padding(14)
                    }
                    .overlay(Color.black.opacity(focused ? 0 : 0.45))
                    .clipShape(RoundedRectangle(cornerRadius: focused ? 30 : 16, style: .continuous))
                    .scaleEffect(focused ? 1.07 : 1)
                    .animation(V1.spatial, value: focused)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 6) {
                Text(episode.name).font(.system(size: 24, weight: .semibold)).foregroundStyle(V1.ink).lineLimit(1)
                if let o = episode.overview, !o.isEmpty {
                    Text(o).font(.system(size: 20)).foregroundStyle(V1.ink2).lineLimit(2)
                }
            }
            .frame(width: V1.card.width, alignment: .leading)
            .opacity(focused ? 1 : 0)
            .offset(y: focused ? 10 : 0)
            .animation(V1.fade, value: focused)
        }
    }
}

/// Actions, design language v1.1: glass when unfocused, solid and ×1.1 when focused. The primary action is lamp gold.
struct V1ActionStyle: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View { V1ActionBody(configuration: configuration, primary: primary) }

    private struct V1ActionBody: View {
        let configuration: ButtonStyleConfiguration
        let primary: Bool
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .font(.system(size: 29, weight: .semibold))
                .foregroundStyle(focused || primary ? Color.black : V1.ink)
                .padding(.horizontal, 44).frame(height: 76)
                .background {
                    if focused || primary {
                        Capsule().fill(primary ? Theme.lamp : V1.ink).opacity(primary && !focused ? 0.86 : 1)
                    } else {
                        Capsule().fill(.ultraThinMaterial).overlay(Capsule().fill(Color.white.opacity(0.06)))
                    }
                }
                .scaleEffect(configuration.isPressed ? 1.04 : (focused ? 1.1 : 1))
                .animation(V1.spatial, value: focused)
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
