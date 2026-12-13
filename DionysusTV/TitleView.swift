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
    /// Geometry for the dot field. Not observed, so a moving card never re-renders the screen.
    @State private var stage = FieldStage()
    @State private var season = 1
    /// Each season keeps the episode it was left on.
    @State private var spot: [Int: Int] = [:]
    @State private var turning = false
    @State private var rest: Task<Void, Never>?

    init(item: MediaItem) { _model = StateObject(wrappedValue: TitleModel(item: item)) }

    /// The seasons are on screen before focus moves to a card, so the focus can reach it.
    @State private var showSeasons = false
    private var inSeasons: Bool { if case .card = focus { return true }; return showSeasons }

    /// The focused season's row top on screen, and the distance between rows (v1.1: 585).
    private let line: CGFloat = 300
    private let gap: CGFloat = 585
    /// The page slide between the title and the seasons: a full screen, so it needs a real spring.
    private let slide = Animation.spring(response: 0.75, dampingFraction: 0.86)

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                V1.page.ignoresSafeArea()
                // one long page: the art and the title slide up together and the seasons come in under them
                art(g.size)
                    .offset(y: inSeasons ? -g.size.height : 0)
                    .animation(slide, value: inSeasons)
                DotFieldView(stage: stage)
                VStack(alignment: .leading, spacing: 0) {
                    header.frame(height: g.size.height, alignment: .bottomLeading)
                    // clipped to its own screen: the rows above the focused season sit at negative offsets and
                    // would otherwise draw over the title
                    wheel(g.size).frame(width: g.size.width, height: g.size.height, alignment: .topLeading).clipped()
                }
                .offset(y: inSeasons ? -g.size.height : 0)
                .animation(slide, value: inSeasons)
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
                season = sn; spot[sn] = ep
                try? await Task.sleep(for: .milliseconds(1200))
                focus = .card(season: sn, episode: ep)
            }
            #endif
        }
        .onChange(of: focus) { _, f in stage.focused = f; moved(f) }
        // Back from the seasons returns to the show; Back from the show leaves it
        .onExitCommand(perform: inSeasons ? { leaveSeasons() } : nil)
        .onChange(of: inSeasons) { _, s in if s { stage.text["header"] = nil } }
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
                .focusEffectDisabled()
                .focused($focus, equals: .resume)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] in stage.frames[Spot.resume] = $0 }
                if model.item.isShow {
                    Button { enterSeasons() } label: { Text("Episodes") }
                        .buttonStyle(V1ActionStyle())
                        .focusEffectDisabled()
                        .focused($focus, equals: .episodes)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] in stage.frames[Spot.episodes] = $0 }
                }
            }
            .padding(.top, 8)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] in stage.text["header"] = $0 }
        .padding(.leading, V1.margin).padding(.bottom, 120)
        .focusSection()
        .defaultFocus($focus, .resume)
        // the seasons sit a screen below, out of the focus engine's reach: down slides them in, then focuses
        .onMoveCommand { if $0 == .down, model.item.isShow { enterSeasons() } }
    }

    /// Until watch state syncs from the server, resume is the first episode of the first season.
    private var resumeSeason: Int { model.seasons.first?.seasonNumber ?? 1 }
    private var resumeLabel: String {
        guard model.item.isShow else { return "Play" }
        return "Play  S\(resumeSeason) E\((spot[resumeSeason] ?? 0) + 1)"
    }

    // MARK: the wheel

    /// Rows sit at fixed slots round one line; turning moves every row by one slot, so the rows above and below
    /// travel with their own content (no separate dimming boxes). Only the seasons near focus are built.
    private func wheel(_ size: CGSize) -> some View {
        let index = model.seasons.firstIndex { $0.seasonNumber == season } ?? 0
        return ZStack(alignment: .topLeading) {
            ForEach(Array(model.seasons.enumerated()), id: \.element.id) { i, s in
                if abs(i - index) <= 2 {
                    let here = i == index
                    row(s.seasonNumber, here: here, width: size.width)
                        // peek: the rows above and below darkened 50%, at about 85%, on the pixels themselves
                        .colorMultiply(here ? .white : Color(white: 0.5))
                        .opacity(here ? 1 : 0.85)
                        .offset(y: line + CGFloat(i - index) * gap)
                }
            }
        }
        // while the wheel turns everything shrinks together, round the focus line
        .scaleEffect(turning ? 0.6 : 1, anchor: UnitPoint(x: V1.margin / size.width, y: (line + 200) / size.height))
        .animation(.smooth(duration: 0.55), value: index)
        .animation(.smooth(duration: 0.5), value: turning)
    }

    private func row(_ n: Int, here: Bool, width: CGFloat) -> some View {
        let eps = model.episodes[n] ?? []
        let at = spot[n] ?? 0
        let step = V1.card.width + V1.gap
        return VStack(alignment: .leading, spacing: 18) {
            Text("Season \(n)").font(.system(size: 34, weight: .bold)).foregroundStyle(V1.ink)
                .scaleEffect(here ? 1.3 : 1, anchor: .bottomLeading)
                .padding(.leading, V1.margin)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] r in stage.text["season\(n)"] = here ? r : nil }
            // no ScrollView: the row slides by its own offset, so the focused episode always sits at the left
            // margin with a sliver of the one before it showing
            HStack(alignment: .top, spacing: V1.gap) {
                if eps.isEmpty {
                    ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.05)).frame(width: V1.card.width, height: V1.card.height) }
                }
                ForEach(Array(eps.enumerated()), id: \.element.id) { i, ep in
                    if i >= at - 1 && i <= at + 4 {
                        V1EpisodeCard(episode: ep, fallback: model.item.backdropPath, focused: focus == .card(season: n, episode: i)) {
                            play(season: n, episode: i)
                        }
                        .focused($focus, equals: .card(season: n, episode: i))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] in stage.frames[Spot.card(season: n, episode: i)] = $0 }
                    } else {
                        Color.clear.frame(width: V1.card.width, height: V1.card.height)
                    }
                }
            }
            .padding(.vertical, 30)
            .padding(.leading, V1.margin)
            .offset(x: -CGFloat(at) * step)
            .animation(V1.spatial, value: at)
            .fixedSize()
            .frame(width: width, alignment: .leading)
        }
        .focusSection()
        .task(id: here) { if here { await model.episodes(for: n) } }
    }

    // MARK: focus

    private func enterSeasons() {
        guard !inSeasons else { return }
        showSeasons = true
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            focus = .card(season: season, episode: spot[season] ?? 0)
        }
    }

    private func leaveSeasons() {
        showSeasons = false
        focus = .resume
    }

    private func moved(_ f: Spot?) {
        guard case .card(let s, let e)? = f else {
            if f == .resume || f == .episodes { showSeasons = false }
            settle(); return
        }
        spot[s] = e
        if s != season {
            season = s; turning = true
            // neighbours load ahead, so a peek never shows an empty row
            Task { for n in [s - 1, s + 1] where model.seasons.contains(where: { $0.seasonNumber == n }) { await model.episodes(for: n) } }
        }
        settle()
    }

    /// About 700 ms of rest springs the wheel back and lets the field clear under the text.
    private func settle() {
        stage.settled = false
        rest?.cancel()
        rest = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            if turning { turning = false }
            stage.settled = true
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
            .buttonStyle(V1CardPress())
            .focusEffectDisabled()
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

/// A card press with no system focus platter (the white box); focus is drawn by the card itself.
struct V1CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).animation(V1.fade, value: configuration.isPressed)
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
