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
    /// Spatial moves: a spring with a small overshoot (the feel of (.34,1.28,.64,1) over 0.65 s). Springs, never
    /// fixed curves, so any move interrupted mid-way turns round from where it is, with its speed.
    static let spatial = Animation.spring(response: 0.55, dampingFraction: 0.74)
    /// Opacity and colour: a critically damped spring, no overshoot, also interruptible.
    static let fade = Animation.smooth(duration: 0.3)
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
        guard seasons.isEmpty, case .tvShow = item, let d = try? await APIService.shared.fetchTVShowDetails(id: item.id) else { return }
        let list = d.seasons.filter { $0.seasonNumber > 0 }
        // every season up front, so a peek never shows an empty row; fetched together and published once (each
        // season published as it came redrew the whole page five times in a row, 0.3-0.7 s stalls on the TV)
        let api = APIService.shared, id = item.id
        let all = await withTaskGroup(of: (Int, [Episode]?).self) { g in
            for s in list { g.addTask { (s.seasonNumber, try? await api.fetchSeasonDetails(tvShowId: id, seasonNumber: s.seasonNumber).episodes) } }
            var r: [Int: [Episode]] = [:]
            for await (n, e) in g { if let e { r[n] = e } }
            return r
        }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            seasons = list
            for (n, e) in all where episodes[n] == nil { episodes[n] = e }
        }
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
    enum Spot: Hashable { case resume, episodes, sources, trailer, source(Int), all, card(season: Int, episode: Int), dPlay, dSources, person(Int), icon(Int) }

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
    /// The show's art colour (v1.3), tinting the primary key.
    @State private var tint = Theme.lamp
    @State private var panel = false
    @State private var panelSources: SourcesModel?
    /// v1.6: no playable release means no Play (grey, focus skips it, focus starts on Trailer).
    @State private var release: ReleaseStatus.State = .unknown
    @State private var hasTrailer = false
    /// Sources: the page for choosing which one Play uses, and the choices made (per episode, or the film).
    @State private var picking: SourcesRequest?
    @State private var chosen: [String: Torrent] = [:]
    /// The episode detail (v1.1), when an episode is held.
    struct Lift { let season: Int; let index: Int; let episode: Episode; let from: LiftFrom }
    @State private var lift: Lift?
    @State private var lifted = false
    @State private var shown = false
    @State private var closing = false
    @State private var liftExtras: EpisodeExtras?
    @State private var liftSources: SourcesModel?
    @State private var panelTask: Task<Void, Never>?
    @State private var panelFade: Double = 1
    /// The pending focus hand-off of the page slide or the Sources panel; any new move cancels it.
    @State private var pageTask: Task<Void, Never>?
    /// v1.9: the sections below the keys, the source Play will use, and the icon keys' state.
    @State private var info: TitleInfo?
    /// In the sections or not. Kept to this one Bool: the focus inside them lives in FilmPage, so moving between
    /// sections redraws the sections only, not the whole page with its glass keys (one slow frame per move).
    @State private var inSections = false
    @State private var cycleSections = false
    @Environment(\.fieldsPaused) private var fieldsPaused
    @State private var planned: Torrent?
    @State private var watched = false
    @State private var favourite = false
    @State private var video: TitleInfo.Video?
    @State private var review: TitleInfo.Review?
    @State private var artTint = Theme.lamp
    @Environment(\.formBack) private var formBack
    @Environment(\.formTop) private var formTop
    @State private var ratings = Ratings()
    @State private var mine: Int?
    /// The focused section sits in the middle of the screen (Adam, 2026-12-14: whatever you are on is centred).
    @State private var debugSection: Int?
    /// The page is built in steps, so opening it never costs one long frame (it was 145 ms in one, the stall at the
    /// start of Form): the top at once, the field and the ratings next, the sections a moment later.
    @State private var built = 0
    init(item: MediaItem) { _model = StateObject(wrappedValue: TitleModel(item: item)) }

    /// A show's three stages (v1.9 item 7, board r28): the top, the wheel, the extras.
    enum ShowStage { case top, eps, more }
    @State private var showStage = ShowStage.top
    @State private var enterExtras = false
    /// Kept for the code that asks "are we on the seasons": the wheel stage, or an episode open over it.
    private var showSeasons: Bool { showStage == .eps }
    private var inSeasons: Bool {
        // the episode detail sits over the seasons, so the page stays on them while it is open and as it closes
        if lift != nil { return true }
        if case .card = focus { return true }
        return showStage == .eps
    }
    private var awayFromTop: Bool { inSeasons || inSections || showStage == .more }

    /// The focused season's row top on screen, and the distance between rows (v1.1: 585).
    private let line: CGFloat = 300
    private let gap: CGFloat = 585
    /// The page slide between the title and the seasons: a full screen, so it needs a real spring.
    private let slide = Animation.spring(response: 0.75, dampingFraction: 0.86)

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                // Form fades the page's ground (colour, art, dots); its words and keys keep their own fades
                V1.page.ignoresSafeArea().formPart(.page)
                // one long page: the art and the title slide up together and the seasons come in under them
                Group { if built >= 1 { art(g.size) } }
                    // the backdrop drops to .2 for the wheel and the extras (v1.9 item 7)
                    .opacity(awayFromTop ? 0.2 : 1)
                    .animation(V1.fade, value: awayFromTop)
                    .formPart(.page)
                if built >= 2 {
                DotFieldView(stage: stage, art: model.item.backdropPath ?? model.item.posterPath)
                    // stopped, not only hidden, while the sections are up
                    .environment(\.fieldsPaused, fieldsPaused || inSections)
                    .opacity(inSections ? 0 : 1)
                    .animation(V1.fade, value: inSections)
                    .formPart(.page)
                }
                if model.item.isShow {
                    showPage(g.size)
                        // off while the detail is open; back on the moment it closes, so focus can go home to the card
                        .disabled(lift != nil && !closing)
                } else {
                    filmPage(g.size)
                }
                // v1.9 item 2: the chips leave with the title text (up 80, fade) for the wheel and the sections
                let away = awayFromTop
                if built >= 2 {
                RatingChips(ratings: ratings, mine: mine)
                    .formPart(.ratings)
                    .frame(width: g.size.width - 96, alignment: .trailing)
                    .offset(y: 64 + (away ? -80 : 0))
                    .opacity(away ? 0 : 1)
                    .animation(V1.spatial, value: away)
                    .allowsHitTesting(false)
                }
                if let l = lift, let m = liftSources {
                    EpisodePanel(show: model.item, episode: l.episode, from: l.from, lifted: lifted, shown: shown, closing: closing,
                                 tint: tint, extras: liftExtras, sources: m,
                                 play: { play(season: l.season, episode: l.index) },
                                 allSources: { picking = sourcesFor(season: l.season, index: l.index) },
                                 focus: $focus)
                        .opacity(panelFade)
                        .transition(.identity)
                }
            }
            .coordinateSpace(name: "stage")
        }
        .ignoresSafeArea()
        // the page is the whole screen, wherever its container placed it (the tab and navigation containers inset
        // it by 160 x 150 and cut the art off, 2026-12-14)
        .modifier(PinToScreen())
        .toolbar(.hidden, for: .tabBar)
        .fullScreenCover(item: $picking) { req in
            SourcePick(request: req, chosen: chosen[pickKey(req.season, req.episode)]?.id) { t in
                chosen[pickKey(req.season, req.episode)] = t
            }
        }
        .fullScreenCover(item: $video) { v in VideoPlayerView(video: v) }
        .overlay {
            if let r = review {
                ReviewPanel(review: r, tint: tint) { review = nil }
                    .transition(.opacity)
            }
        }
        .animation(V1.fade, value: review?.id)
        .task {
            // one heavy part per step, never two in the same frame of the flight
            try? await Task.sleep(for: .milliseconds(80))
            built = 1      // the backdrop
            try? await Task.sleep(for: .milliseconds(170))
            built = 2      // the field, the ratings and the logo
            // the sections only once the opening is over: built during it, each one cost the flight a frame
            try? await Task.sleep(for: .milliseconds(200))
            while FormState.shared.phase == .opening { try? await Task.sleep(for: .milliseconds(50)) }
            withAnimation(V1.fade) { built = 3 }
        }
        .task {
            // v1.7: the title's accent is its logo's colour, resolved before it is drawn (no colour change on screen)
            tint = await Accent.of(model.item)
            artTint = await Accent.ofArt(model.item)
        }
        .task {
            let i = await TitleInfoService.shared.info(for: model.item)
            // the sections' pictures fetched and decoded before they are reached, so going down never waits on them
            let vids: [URL] = i.videos.compactMap { URL(string: "https://i.ytimg.com/vi/\($0.id)/hqdefault.jpg") }
            let faces: [URL] = i.people.prefix(12).compactMap { tmdbURL($0.profilePath, "w185") }
            let films: [MediaItem] = (i.collection?.films ?? []) + i.more
            let posters: [URL] = films.prefix(16).compactMap { tmdbURL($0.posterPath, "w500") }
            ArtMemo.warm(vids + faces + posters)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-formDemo") { log("mark: info lands") }
            #endif
            withAnimation(V1.fade) { info = i }
        }
        .task {
            watched = !model.item.isShow && TraktService.shared.watchedMovieIDs.contains(model.item.id)
            favourite = await TraktDiscover.shared.isFavourite(model.item)
            mine = await TraktDiscover.shared.myRating(model.item)
        }
        .task {
            let r = await RatingsService.shared.ratings(for: model.item)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-formDemo") { log("mark: ratings land") }
            #endif
            ratings = r
        }
        .task(id: formTop) {
            await model.load()
            // a page built ahead (Form's preload) does not ask the server for sources until it is really opened
            guard formTop || formBack == nil else { return }
            await checkRelease()
            await planSource()
            #if DEBUG
            // -focus sources|trailer|resume: put focus on a key at launch, for simulator screenshots
            if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-focus"), i + 1 < ProcessInfo.processInfo.arguments.count {
                try? await Task.sleep(for: .seconds(1.5))
                let w = ProcessInfo.processInfo.arguments[i + 1]
                // -focus section<n>: a section, to check where the page puts it
                if w.hasPrefix("section"), let n = Int(w.dropFirst(7)) {
                    for _ in 0..<20 where info == nil { try? await Task.sleep(for: .milliseconds(500)) }
                    try? await Task.sleep(for: .seconds(1))
                    debugSection = n
                }
                else { focus = ["sources": .sources, "trailer": .trailer][w] ?? .resume; try? await Task.sleep(for: .milliseconds(300)); log("focus: \(w) -> \(String(describing: focus))") }
            }
            #endif
            #if DEBUG
            // -wheelCycle: the real path on the TV, measured: Down into the wheel, turn the seasons, back up
            if ProcessInfo.processInfo.arguments.contains("-wheelCycle"), model.item.isShow {
                try? await Task.sleep(for: .seconds(3))
                Hitch.shared.start(); Hitch.shared.label = "top idle"
                try? await Task.sleep(for: .seconds(2))
                Hitch.shared.label = "enter wheel"; enterSeasons()
                try? await Task.sleep(for: .seconds(1.5))
                let ns = model.seasons.map(\.seasonNumber)
                for n in ns.dropFirst().prefix(3) + ns.prefix(3).reversed() {
                    Hitch.shared.label = "turn to \(n)"; focus = .card(season: n, episode: spot[n] ?? 0)
                    try? await Task.sleep(for: .seconds(1.2))
                }
                Hitch.shared.label = "across"
                for e in [1, 2, 3, 2, 1, 0] { focus = .card(season: ns[0], episode: e); try? await Task.sleep(for: .milliseconds(500)) }
                Hitch.shared.label = "leave wheel"; leaveSeasons()
                try? await Task.sleep(for: .seconds(1.5))
                Hitch.shared.flush(); log("hitch: done")
            }
            // -seasons <season> <episode>: land in the wheel at launch, for the simulator
            let a = ProcessInfo.processInfo.arguments
            if let i = a.firstIndex(of: "-seasons"), i + 2 < a.count, let sn = Int(a[i + 1]), let ep = Int(a[i + 2]) {
                await model.episodes(for: sn)
                showStage = .eps
                season = sn; spot[sn] = ep
                try? await Task.sleep(for: .milliseconds(1200))
                focus = .card(season: sn, episode: ep)
                // -episode: then hold it, to see the detail
                if a.contains("-episode") {
                    try? await Task.sleep(for: .milliseconds(1500))
                    let measure = a.contains("-episodeCycle")
                    if measure { Hitch.shared.start(); Hitch.shared.label = "wheel idle"; try? await Task.sleep(for: .seconds(2)) }
                    if measure { Hitch.shared.label = "episode open" }
                    openEpisode(season: sn, index: ep)
                    if measure {
                        try? await Task.sleep(for: .seconds(1.2)); Hitch.shared.label = "episode idle"
                        try? await Task.sleep(for: .seconds(2)); Hitch.shared.label = "episode close"
                        closeEpisode()
                        try? await Task.sleep(for: .seconds(1.2)); Hitch.shared.label = "wheel after"
                        for i in [ep + 1, ep + 2, ep + 1, ep] { focus = .card(season: sn, episode: i); try? await Task.sleep(for: .milliseconds(500)) }
                        Hitch.shared.label = "open again"
                        openEpisode(season: sn, index: ep)
                        try? await Task.sleep(for: .seconds(1.5)); Hitch.shared.label = "close again"
                        closeEpisode()
                        try? await Task.sleep(for: .seconds(1.2))
                        Hitch.shared.flush(); log("hitch: done")
                    }
                }
            }
            #endif
        }
        #if DEBUG
        // -detailCycle: on the TV, step focus through the page and log dropped frames per stage
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-detailCycle") else { return }
            for _ in 0..<40 where info == nil { try? await Task.sleep(for: .milliseconds(250)) }
            try? await Task.sleep(for: .seconds(3))
            let n = TitleSectionsCount.of(info)
            log("cycle: \(n) sections")
            Task { @MainActor in for i in 0..<120 { try? await Task.sleep(for: .seconds(1)); log("beat \(i)") } }
            defer { log("cycle: task ended, cancelled \(Task.isCancelled)") }
            Hitch.shared.start(); Hitch.shared.label = "top idle"
            try? await Task.sleep(for: .seconds(3))
            Hitch.shared.label = "keys"
            for k in [TitleView.Spot.sources, .icon(0), .icon(1), .sources, .resume] { focus = k; try? await Task.sleep(for: .milliseconds(700)) }
            // the sections' part runs in FilmPage, which owns their focus
            cycleSections = true
            while cycleSections { try? await Task.sleep(for: .milliseconds(200)) }
            Hitch.shared.label = "back to keys"
            focus = .resume
            try? await Task.sleep(for: .seconds(2))
            Hitch.shared.label = "top idle 2"
            try? await Task.sleep(for: .seconds(3))
            Hitch.shared.flush(); log("hitch: done")
        }
        #endif
        .onChange(of: focus) { _, f in
            // while the panel is up the field rests; while it closes the wheel is live and every move counts
            if lift != nil, !closing { stage.focused = nil; return }
            // moved off the card while it was landing: the rest of the panel gets out of the way at once
            if let l = lift, closing, f != .card(season: l.season, episode: l.index) { dropPanel() }
            stage.focused = f; moved(f)
        }
        // Back from the seasons returns to the show; Back from the show leaves it
        .onExitCommand(perform: lift != nil ? { closeEpisode() } : inSections ? { focus = playable ? .resume : .sources } : panel ? { pageTask?.cancel(); withAnimation(.bouncy(duration: 0.45)) { panel = false }; focus = .resume } : showStage == .more ? { toWheel() } : inSeasons ? { leaveSeasons() } : formBack)
        .onChange(of: panel) { _, open in if open { openPanel() } }
        .onChange(of: inSeasons) { _, s in if s { stage.text["meta"] = nil; stage.text["overview"] = nil } }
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
                // v1.3: the art fades out above the words, so the show text sits on black
                LinearGradient(stops: [.init(color: .clear, location: 0.18), .init(color: V1.page.opacity(0.85), location: 0.4), .init(color: V1.page, location: 0.5)], startPoint: .top, endPoint: .bottom)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .frame(width: size.width, height: size.height)
        .ignoresSafeArea()
    }

    /// v1.9 top: fixed slots from the top (board r28): the logo in a 560 x 180 box, the meta line, the keys, then
    /// three lines of overview. Nothing in it moves when the data arrives.
    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                if built >= 2 { TitleMark(item: model.item, maxWidth: 560, maxHeight: 180) }
            }
                .frame(width: 560, height: 180, alignment: .bottomLeading)
                .formPart(.logo)
            HStack(spacing: 18) {
                if let note = releaseNote {
                    Text(note).font(.system(size: 24, weight: .semibold)).foregroundStyle(tint)
                }
                // fades in once it is complete, rather than swapping a short line for a long one
                Text(metaLine).font(.system(size: 24, weight: .medium)).foregroundStyle(V1.ink2)
                    .opacity(info == nil ? 0 : 1)
                    .animation(V1.fade, value: info == nil)
            }
            .lineLimit(1)
            .frame(height: 36, alignment: .leading)
            .formPart(.meta)
            .padding(.top, 22)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] in stage.text["meta"] = $0 }
            V1ActionRow(label: resumeLabel, tint: tint, art: artTint, panel: $panel, sources: panelSources,
                        playable: playable,
                        play: { play(season: resumeSeason, episode: spot[resumeSeason] ?? 0) },
                        all: { if let r = panelSources?.request { router.openSources = r } },
                        openSources: { picking = sourcesFor(season: resumeSeason, index: spot[resumeSeason] ?? 0) },
                        meter: meter, icons: icons,
                        focus: $focus, stage: stage)
            .formPart(.keys)
            .padding(.top, 28)
            Text(model.item.underlyingMedia.overview).font(.system(size: 24)).lineSpacing(4).foregroundStyle(V1.ink2).lineLimit(3)
                .frame(width: 820, alignment: .topLeading)
                .formPart(.overview)
                .padding(.top, 30)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] in stage.text["overview"] = $0 }
        }
        .padding(.leading, 120).padding(.top, 170)
        .focusSection()
        .defaultFocus($focus, playable ? .resume : .sources)
        // the seasons sit a screen below, out of the focus engine's reach: down slides them in, then focuses
        .onMoveCommand { if $0 == .down, !panel, model.item.isShow { enterSeasons() } }
    }

    /// A film's page: the top, then the sections from 760 down (FilmPage, which owns the focus in the sections).
    private func filmPage(_ size: CGSize) -> some View {
        FilmPage(header: header.frame(width: size.width, height: 760, alignment: .topLeading), size: size,
                 item: model.item, info: built >= 3 ? info : nil, tint: tint, stage: stage,
                 openTitle: { router.openDetail = $0 }, playVideo: { video = $0 }, openReview: { review = $0 },
                 inSections: $inSections, debugSection: debugSection, cycle: $cycleSections)
    }

    private func pickKey(_ s: Int?, _ e: Int?) -> String { model.item.isShow ? "\(s ?? 0)-\(e ?? 0)" : "film" }
    private func sourcesFor(season s: Int, index i: Int) -> SourcesRequest {
        guard model.item.isShow else { return SourcesRequest(item: model.item, season: nil, episode: nil) }
        let e = model.episodes[s]?[safe: i]?.episodeNumber ?? i + 1
        return SourcesRequest(item: model.item, season: s, episode: e)
    }
    /// The chosen source in a few words, under the keys.
    private func chosenLabel(season s: Int, index i: Int) -> String? {
        let r = sourcesFor(season: s, index: i)
        guard let t = chosen[pickKey(r.season, r.episode)] else { return nil }
        return [PlaySession.label(PlayResolve.Candidate(name: t.name, magnet: t.magnet ?? "", cached: t.rdCached == true, size: t.size, quality: t.quality)), t.size].compactMap { $0 }.joined(separator: " · ")
    }

    private var playable: Bool { if case .coming = release { return false }; return release != .theatres }
    /// A future date first, in lamp gold (v1.6 item 16); "In theatres" when that is all there is.
    private var releaseNote: String? {
        switch release {
        case .coming(let d?): return d.formatted(.dateTime.month(.wide).day().year())
        case .theatres: return "In theatres"
        default: return nil
        }
    }

    private func checkRelease() async {
        let s = resumeSeason, i = spot[s] ?? 0
        let ep = model.episodes[s]?[safe: i]
        let r = await ReleaseStatus.of(model.item, season: model.item.isShow ? s : nil,
                                       episode: model.item.isShow ? (ep?.episodeNumber ?? i + 1) : nil, airDate: ep?.airDate)
        log("release: \(model.item.title) s\(s) i\(i) ep \(ep?.episodeNumber ?? -1) aired \(ep?.airDate ?? "nil") -> \(r)")
        withAnimation(V1.fade) { release = r }
        // nothing to play: focus starts on the trailer (v1.6 item 16), unless the user has already moved on
        await focusTrailer()
    }

    /// The trailer key may arrive after the release check, and a brand-new key takes a frame to be focusable.
    private func focusTrailer() async {
        // v1.9: a grey Play does not take focus; Sources does
        guard !playable else { return }
        for wait in [60, 200] {
            try? await Task.sleep(for: .milliseconds(wait))
            if !inSections, [nil, .resume].contains(focus) { focus = .sources }
        }
    }

    /// What Play will use, for the Sources key's meter: the chosen source, else the one the picker recommends.
    private func planSource() async {
        try? await Task.sleep(for: .milliseconds(900))
        let r = sourcesFor(season: resumeSeason, index: spot[resumeSeason] ?? 0)
        let m = SourcesModel(request: r)
        await m.load()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-formDemo") { log("mark: sources land") }
        #endif
        guard !Task.isCancelled else { return }
        panelSources = m
        withAnimation(V1.fade) { planned = m.rows.first { $0.id == m.recommendedID } ?? m.rows.first }
    }
    private var meter: SourceMeter? {
        let r = sourcesFor(season: resumeSeason, index: spot[resumeSeason] ?? 0)
        return (chosen[pickKey(r.season, r.episode)] ?? planned).map(SourceMeter.init)
    }

    /// The round keys after Sources: watched (films) and favourite. Playlist, Download and Rate come with their rooms.
    private var icons: [IconKey] {
        var k: [IconKey] = []
        if !model.item.isShow {
            k.append(IconKey(id: "watched", symbol: "checkmark.circle", on: watched) {
                watched.toggle()
                Task { let ok = await TraktDiscover.shared.toggleWatched(model.item); if !ok { watched.toggle() } }
            })
        }
        k.append(IconKey(id: "favourite", symbol: "heart", on: favourite) {
            favourite.toggle()
            Task { let ok = await TraktDiscover.shared.setFavourite(model.item, on: favourite); if !ok { favourite.toggle() } }
        })
        return k
    }

    /// Year, rating, runtime and genres, one line.
    private var metaLine: String {
        guard let i = info else { return model.item.meta }
        return [model.item.year, i.certification, i.runtime.flatMap { $0 > 0 ? TitleInfoService.duration($0) : nil },
                i.genres.prefix(2).joined(separator: ", ")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    /// Until watch state syncs from the server, resume is the first episode of the first season.
    private var resumeSeason: Int { model.seasons.first?.seasonNumber ?? 1 }
    private var resumeLabel: String {
        guard model.item.isShow else { return "Play" }
        return "Play  S\(resumeSeason) E\((spot[resumeSeason] ?? 0) + 1)"
    }

    // MARK: the wheel

    /// A show's page on one screen (v1.9 item 7): the title text lifts away (-80, fade) for the wheel, the wheel
    /// peeks 620 below on the top stage and rises 420 and fades for the extras.
    private func showPage(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            header.frame(width: size.width, height: size.height, alignment: .topLeading)
                .offset(y: showStage == .top ? 0 : -80)
                .opacity(showStage == .top ? 1 : 0)
                .animation(V1.spatial, value: showStage)
                .disabled(showStage != .top)
            wheel(size)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .clipped()
                // the board's top and bottom fades (9%), painted over rather than masked
                .overlay(alignment: .top) { LinearGradient(colors: [V1.page, V1.page.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 97).allowsHitTesting(false).opacity(showStage == .eps ? 1 : 0) }
                .offset(y: showStage == .top ? 620 : showStage == .more ? -420 : 0)
                .opacity(showStage == .more ? 0 : 1)
                .animation(.spring(response: 0.7, dampingFraction: 0.86), value: showStage)
                // out of the focus engine's reach on the top stage, so left and right stay on the keys
                .disabled(showStage != .eps && lift == nil)
                // past either end the wheel hands on, turning or not: up to the title, down to the extras
                .onMoveCommand { d in
                    guard showStage == .eps, lift == nil, case .card(let s, _)? = focus else { return }
                    let first = model.seasons.first?.seasonNumber, last = model.seasons.last?.seasonNumber
                    if d == .up, s == first { leaveSeasons() }
                    if d == .down, s == last { toExtras() }
                }
            FilmPage(header: Color.clear.frame(width: size.width, height: 760), size: size,
                     item: model.item, info: built >= 3 ? info : nil, tint: tint, stage: stage,
                     openTitle: { router.openDetail = $0 }, playVideo: { video = $0 }, openReview: { review = $0 },
                     inSections: $inSections, debugSection: nil, cycle: $cycleSections,
                     enter: $enterExtras, onLeaveTop: { toWheel() })
                .opacity(showStage == .more ? 1 : 0)
                .animation(V1.fade, value: showStage)
                .disabled(showStage != .more)
        }
    }

    /// The drum (board r28): rows 500 apart round a line at 300 (540 while turning), the whole drum at .86 (.6
    /// while turning) round (120, 580). Neighbours show at .85 under a .5 shade at rest; while turning they fall
    /// off 1, .62, .3, .12. Only the seasons near focus are built.
    private func wheel(_ size: CGSize) -> some View {
        let index = model.seasons.firstIndex { $0.seasonNumber == season } ?? 0
        let top = showStage == .top
        return ZStack(alignment: .topLeading) {
            ForEach(Array(model.seasons.enumerated()), id: \.element.id) { i, s in
                let d = i - index, ad = abs(d)
                // only the rows that can be seen: the current one on the top stage, its neighbours at rest, two more
                // while turning (every row of every season built at once blocked the main thread for 0.7 s)
                if ad <= (top ? 0 : turning ? 3 : 1) {
                    let here = d == 0
                    let alpha: Double = top ? (here ? 1 : 0) : turning ? [1, 0.62, 0.3, 0.12][ad] : (here ? 1 : ad == 1 ? 0.85 : 0)
                    row(s, here: here, width: size.width)
                        .overlay { V1.page.opacity(here || turning || top ? 0 : 0.5).padding(.bottom, -40).allowsHitTesting(false) }
                        .opacity(alpha)
                        .offset(y: 300 + CGFloat(d) * (turning ? 540 : 500))
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .scaleEffect(turning ? 0.6 : 0.86, anchor: UnitPoint(x: 120 / size.width, y: 580 / size.height))
        .offset(y: turning ? -10 : -30)
        .animation(.spring(response: 0.75, dampingFraction: 0.8), value: index)
        .animation(.spring(response: 0.75, dampingFraction: 0.8), value: turning)
    }

    private func row(_ s: SeasonSummary, here: Bool, width: CGFloat) -> some View {
        let n = s.seasonNumber
        let eps = model.episodes[n] ?? []
        let at = spot[n] ?? 0
        let year = eps.compactMap { $0.airDate?.prefix(4) }.first.map(String.init)
        return ZStack(alignment: .topLeading) {
            // the label: "Season n" and its count and year; the current one lifts 34 and grows 1.3 at rest
            HStack(spacing: 16) {
                Text("Season \(n)").font(.system(size: 32, weight: .bold)).foregroundStyle(V1.ink)
                Text([eps.isEmpty ? nil : "\(eps.count) episodes", year].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 22, weight: .medium)).foregroundStyle(V1.ink3)
            }
            .frame(height: 60)
            .scaleEffect(here && !turning ? 1.3 : 1, anchor: .leading)
            .offset(y: here && !turning ? -34 : 0)
            .padding(.leading, 120)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] r in stage.text["season\(n)"] = here ? r : nil }
            // the episodes: 520 wide, 40 apart, the focused one at the margin with 30 of the one before showing
            HStack(alignment: .top, spacing: 40) {
                if eps.isEmpty {
                    ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.05)).frame(width: 520, height: 292) }
                }
                ForEach(Array(eps.enumerated()), id: \.element.id) { i, ep in
                    // only the cards near the focused one are real; the rest hold their place empty, so nothing moves
                    if i < at - 3 || i > at + 5, !(lift?.season == n && lift?.index == i) {
                        Color.clear.frame(width: 520, height: 292)
                    } else {
                    V1EpisodeCard(episode: ep, fallback: model.item.backdropPath,
                                  // the held card keeps its focused size under the panel, so the still lands on it exactly
                                  focused: focus == .card(season: n, episode: i) || (lift?.season == n && lift?.index == i),
                                  near: i >= at - 2 && i <= at + 5,
                                  hidden: lift?.season == n && lift?.index == i,
                                  rowCurrent: here, past: i < at, overview: !turning,
                                  onHold: { openEpisode(season: n, index: i) }) {
                        play(season: n, episode: i)
                    }
                    .focused($focus, equals: .card(season: n, episode: i))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] in stage.frames[Spot.card(season: n, episode: i)] = $0 }
                    }
                }
            }
            .padding(.leading, 120)
            .offset(x: (at > 0 ? 30 : 0) - CGFloat(at) * 560, y: 92)
            .animation(.spring(response: 0.6, dampingFraction: 0.8), value: at)
            .fixedSize()
            .frame(width: width, alignment: .leading)
        }
        .frame(width: width, height: 560, alignment: .topLeading)
        .focusSection()
        .task(id: here) { if here { await model.episodes(for: n) } }
    }

    // MARK: focus

    /// Down from the title. Interruptible: Back straight after it slides back from wherever it is, and the pending
    /// focus hand-off is dropped so it never pulls the page down again.
    private func enterSeasons() {
        guard !inSeasons else { return }
        withAnimation(V1.spatial) { showStage = .eps }
        pageTask?.cancel()
        pageTask = Task {
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled, showStage == .eps else { return }
            focus = .card(season: season, episode: spot[season] ?? 0)
        }
    }

    /// The Sources panel lists the resume episode's sources, the recommended one first.
    private func openPanel() {
        let s = resumeSeason, i = spot[s] ?? 0
        let ep = model.episodes[s]?[safe: i]?.episodeNumber ?? i + 1
        let req = model.item.isShow ? SourcesRequest(item: model.item, season: s, episode: ep) : SourcesRequest(item: model.item, season: nil, episode: nil)
        let m = panelSources?.request == req ? panelSources! : SourcesModel(request: req)
        panelSources = m
        pageTask?.cancel()
        pageTask = Task {
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, panel else { return }
            focus = m.rows.isEmpty ? .all : .source(0)
            if m.rows.isEmpty { await m.load() }
            // only if the user is still waiting on the panel's first row
            guard !Task.isCancelled, panel else { return }
            if focus == .all, !m.rows.isEmpty { focus = .source(0) }
        }
    }

    // MARK: episode detail

    /// Long-press: the panel grows out of this card. The lifted parts start where the card draws them.
    /// Long-press: the panel grows out of this card. Everything here is interruptible: Back at any moment reverses
    /// from wherever it is, holding the same card while it closes turns it round, and holding another card while
    /// one closes finishes the first at once and opens the new one.
    private func openEpisode(season s: Int, index i: Int) {
        if let l = lift {
            guard closing else { return }
            if l.season == s && l.index == i { reopenEpisode(); return }
            // another card: the closing one lands at once
            panelTask?.cancel()
            var swap = Transaction(); swap.disablesAnimations = true
            withTransaction(swap) { lift = nil; closing = false; lifted = false; shown = false }
        }
        guard let ep = model.episodes[s]?[safe: i], let f = stage.frames[Spot.card(season: s, episode: i)] else { return }
        let still = CGRect(x: f.minX, y: f.minY, width: V1.card.width, height: V1.card.height)
            .insetBy(dx: -V1.card.width * 0.035, dy: -V1.card.height * 0.035)
        let nameY = f.minY + V1.card.height + 22
        let from = LiftFrom(still: still, name: CGRect(x: f.minX, y: nameY, width: V1.card.width, height: 29),
                            overview: CGRect(x: f.minX, y: nameY + 29 + 8, width: V1.card.width, height: 54))
        let m = SourcesModel(request: SourcesRequest(item: model.item, season: s, episode: ep.episodeNumber))
        liftSources = m; liftExtras = nil
        lifted = false; shown = false; closing = false; panelFade = 1
        lift = Lift(season: s, index: i, episode: ep, from: from)
        stage.focused = nil; stage.settled = false
        panelTask?.cancel()
        panelTask = Task {
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            withAnimation(Panel.open) { lifted = true }
            shown = true
            await claimPlay()
        }
        Task { liftExtras = await EpisodeExtrasService.shared.extras(show: model.item.id, season: s, episode: ep.episodeNumber) }
        Task { await m.load() }
    }

    /// Focus moves into the panel, unless the user has already gone somewhere (or backed out).
    private func claimPlay() async {
        for wait in [200, 300] {
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled, lift != nil, !closing else { return }
            if focus != .dPlay && focus != .dSources && !isPerson(focus) { focus = .dPlay }
        }
    }
    private func isPerson(_ f: Spot?) -> Bool { if case .person? = f { return true }; return false }

    /// Held again while it was closing: the same springs turn round from where they are.
    private func reopenEpisode() {
        panelTask?.cancel()
        closing = false
        stage.focused = nil
        withAnimation(Panel.open) { lifted = true }
        shown = true
        panelTask = Task { await claimPlay() }
    }

    /// Back, at any point (even mid-open): text leaves, the surface and the lifted parts spring back from wherever
    /// they are, and focus is home on the card at once, so the remote is live again straight away.
    private func closeEpisode() {
        guard let l = lift, !closing else { return }
        panelTask?.cancel()
        closing = true; shown = false
        let home = Spot.card(season: l.season, episode: l.index)
        // the field makes room for the card while it travels, not all at once when it lands
        stage.focused = home
        withAnimation(Panel.close) { lifted = false }
        panelTask = Task {
            // the wheel is live again from this frame; focus goes back to the held card unless the user moved on
            try? await Task.sleep(for: .milliseconds(20))
            guard !Task.isCancelled else { return }
            if !isCard(focus) { focus = home }
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            if !isCard(focus) { focus = home }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            // the row's card takes over in the same frame: no fade on either side, so nothing shows through
            var swap = Transaction(); swap.disablesAnimations = true
            withTransaction(swap) { lift = nil; closing = false }
            settle()
        }
    }
    /// The user has moved on mid-close: the panel fades out fast instead of landing on a card that is sliding away.
    private func dropPanel() {
        panelTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) { panelFade = 0 }
        panelTask = Task {
            try? await Task.sleep(for: .milliseconds(170))
            guard !Task.isCancelled else { return }
            var swap = Transaction(); swap.disablesAnimations = true
            withTransaction(swap) { lift = nil; closing = false; panelFade = 1 }
        }
    }

    private func isCard(_ f: Spot?) -> Bool { if case .card? = f { return true }; return false }

    private func leaveSeasons() {
        pageTask?.cancel()
        withAnimation(V1.spatial) { showStage = .top }
        focus = playable ? .resume : .sources
    }
    /// Down at the last season: the extras.
    private func toExtras() {
        guard showStage == .eps, info.map({ TitleSectionsCount.of($0) > 0 }) == true else { return }
        pageTask?.cancel()
        withAnimation(V1.spatial) { showStage = .more }
        enterExtras = true
    }
    /// Up from the first extra, or Back from the extras: the wheel, on the episode it was left on.
    private func toWheel() {
        withAnimation(V1.spatial) { showStage = .eps }
        pageTask?.cancel()
        pageTask = Task {
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, showStage == .eps else { return }
            focus = .card(season: season, episode: spot[season] ?? 0)
        }
    }

    private func moved(_ f: Spot?) {
        guard case .card(let s, let e)? = f else {
            if (f == .resume || f == .sources), showStage == .eps { withAnimation(V1.spatial) { showStage = .top } }
            settle(); return
        }
        if s == season, case let was = spot[s] ?? 0, was != e { stage.sweep(dx: CGFloat(e - was) * (V1.card.width + V1.gap)) }
        spot[s] = e
        // left or right inside a season: that season is the one, so the wheel zooms back in at once
        if s == season, turning { turning = false }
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
            if let d = ReleaseStatus.day(ep?.airDate), d > Date() { return }
            let n = ep?.episodeNumber ?? episode + 1
            router.play(PlayRequest(item: model.item, season: season, episode: n, source: chosen[pickKey(season, n)]?.magnet), from: stage)
        } else {
            guard playable else { return }
            router.play(PlayRequest(item: model.item, season: nil, episode: nil, source: chosen["film"]?.magnet), from: stage)
        }
    }
}

/// An episode card, design language v1 3.6: focus scales it 1.07 and rounds it from 16 to 30, full brightness;
/// unfocused cards sit at 55%. The name and the overview show under the focused card.
struct V1EpisodeCard: View {
    let episode: Episode
    let fallback: String?
    let focused: Bool
    var near = true
    var hidden = false
    /// Board r28: the cards of other seasons sit at .4, watched ones at .38, unaired ones at .4 and greyer, the rest
    /// of the current season at .55. The focused one is ×1.07 with 30 corners at full brightness.
    var rowCurrent = true
    var past = false
    var overview = true
    var onHold: (() -> Void)?
    let action: () -> Void
    /// A hold opens the detail; the release after it must not also play.
    @State private var hold = HoldFlag()
    /// Once near, the art stays, so sliding back never blanks a card.
    @State private var seen = false

    private var future: Bool { (ReleaseStatusDay.of(episode.airDate) ?? .distantPast) > Date() }
    private var shade: (Double, Double) {
        if focused { return (1, 1) }
        if !rowCurrent { return (0.4, 0.6) }
        if future { return (0.4, 0.4) }
        if past { return (0.38, 0.6) }
        return (0.55, 0.8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { if hold.held { hold.held = false } else { action() } } label: {
                Art(url: (near || seen) ? tmdbURL(episode.stillPath ?? fallback, "w780") : nil)
                    .frame(width: 520, height: 292)
                    .background(Color.white.opacity(0.05))
                    .colorMultiply(Color(white: shade.0))
                    .overlay(alignment: .topLeading) {
                        Text("\(episode.episodeNumber)").font(.system(size: 20, weight: .heavy)).foregroundStyle(V1.ink)
                            .padding(.horizontal, 12).frame(height: 34).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10)).padding(16)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: focused ? 30 : 16, style: .continuous))
                    .scaleEffect(focused ? 1.07 : 1)
                    .animation(.spring(response: 0.55, dampingFraction: 0.74), value: focused)
                    .animation(.easeOut(duration: 0.4), value: shade.0)
            }
            // v1.1: a long-press opens the episode, a plain click plays. tvOS sends no long-press gesture to a
            // Button, so the hold is timed from the press itself.
            .buttonStyle(V1CardPress(hold: hold, onHold: onHold))
            .onChange(of: near, initial: true) { _, n in if n { seen = true } }
            .focusEffectDisabled()
            HStack(spacing: 10) {
                Text("E\(episode.episodeNumber)").foregroundStyle(future ? V1.ink3 : V1.ink)
                Text(episode.name).foregroundStyle(focused ? V1.ink : V1.ink2)
            }
            .font(.system(size: 24, weight: .semibold)).lineLimit(1)
            .opacity(past && !focused ? 0.6 : 1)
            .frame(width: 520, alignment: .leading)
            .padding(.top, 22)
            if let o = episode.overview, !o.isEmpty {
                Text(o).font(.system(size: 20)).lineSpacing(4).foregroundStyle(V1.ink3).lineLimit(2)
                    .frame(width: 520, alignment: .leading)
                    .padding(.top, 8)
                    .opacity(focused && overview ? 1 : 0)
                    .animation(.easeOut(duration: 0.35), value: focused && overview)
            }
        }
        // lifted into the panel: the panel draws it until it lands back, and it comes back in one frame. Not quite
        // zero: tvOS will not focus an invisible view, and focus has to be home (the card lit) before it lands
        .opacity(hidden ? 0.02 : 1)
        .animation(nil, value: hidden)
    }
}

/// A TMDB day, read anywhere (ReleaseStatus.day is main-actor).
enum ReleaseStatusDay {
    /// One formatter, made once: one per card per redraw blocked the main thread for seconds on a show's wheel.
    nonisolated(unsafe) private static let f: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    nonisolated(unsafe) private static var memo: [String: Date] = [:]
    static func of(_ s: String?) -> Date? {
        guard let s, s.count >= 10 else { return nil }
        let k = String(s.prefix(10))
        if let d = memo[k] { return d }
        let d = f.date(from: k)
        if let d { memo[k] = d }
        return d
    }
}

/// The title's actions, design language v1.3: Resume in clear glass tinted with the art colour, and a Sources key
/// that grows into its own panel (one glassEffectID, swapped with if/else). Resume sits outside the glass
/// container so the two never fuse; it steps back while the panel is open. Scaled for ten feet.
struct V1ActionRow: View {
    let label: String
    let tint: Color
    /// The art's colour: the Sources meter's lit dots (two-colour rule).
    var art: Color = Theme.lamp
    @Binding var panel: Bool
    let sources: SourcesModel?
    var playable = true
    let play: () -> Void
    let all: () -> Void
    var openSources: () -> Void = {}
    /// What Play will use (v1.9 item 1), shown on the Sources key.
    var meter: SourceMeter? = nil
    var icons: [IconKey] = []
    var focus: FocusState<TitleView.Spot?>.Binding
    let stage: FieldStage
    @Namespace private var ns

    /// v1.9: 66 tall, Play 320 wide, the round keys 66.
    private let h: CGFloat = 66, r: CGFloat = 17

    var body: some View {
        // one row, each key in its own slot: the Sources key is a plain glass key now (its morph id, kept from the
        // old panel, made the glass trail the page by its own animation, 2026-12-14)
        HStack(spacing: 16) {
            Button(action: play) {
                Label(label, systemImage: "play.fill").font(.system(size: 24, weight: .semibold)).keyInk()
                    .frame(width: 320, height: h)
            }
            .v1Key(primary: true, tint: tint, corner: r)
            .focused(focus, equals: .resume)
            // not released: grey, and disabled so focus skips it
            .disabled(!playable)
            .opacity(playable ? 1 : 0.38)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] in stage.frames[TitleView.Spot.resume] = $0 }
            Button { openSources() } label: {
                HStack(spacing: 14) {
                    Text("Sources").font(.system(size: 24, weight: .semibold))
                    // the meter's slot is always there, so the keys after it never move when it arrives
                    QualityMeter(tier: meter?.tier ?? 0, colour: art).opacity(meter == nil ? 0 : 1)
                    Text(meter?.res ?? "1080p").font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(meter?.tier == 4 ? tint : Color.white)
                        .frame(width: 66, alignment: .leading)
                        .opacity(meter == nil ? 0 : 1)
                }
                .keyInk()
                .padding(.horizontal, 28).frame(height: h)
                .animation(V1.fade, value: meter)
            }
            .v1Key(primary: false, tint: tint, corner: r)
            .focused(focus, equals: .sources)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stage")) } action: { [stage] in stage.frames[TitleView.Spot.sources] = $0 }
            // the gap before the icon keys
            Color.clear.frame(width: 12, height: h)
            ForEach(Array(icons.enumerated()), id: \.element.id) { i, k in
                Button(action: k.action) {
                    Image(systemName: k.on ? k.symbol + ".fill" : k.symbol)
                        .font(.system(size: 30, weight: .regular))
                        .foregroundStyle(k.on ? tint : Color.white)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: h, height: h)
                }
                .v1Key(primary: false, tint: tint, corner: h / 2)
                .focused(focus, equals: .icon(i))
            }
        }
    }
}

/// What Play will use, as the Sources key shows it: four dots lit by tier, and the resolution.
struct SourceMeter: Equatable {
    let tier: Int
    let res: String
    init(_ t: Torrent) {
        let q = ((t.quality ?? "") + " " + t.name).lowercased()
        if q.contains("2160") || q.contains("4k") || q.contains("uhd") { tier = 4; res = "4K" }
        else if q.contains("1080") { tier = 3; res = "1080p" }
        else if q.contains("720") { tier = 2; res = "720p" }
        else { tier = 1; res = "SD" }
    }
}

struct QualityMeter: View {
    let tier: Int
    let colour: Color
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<4, id: \.self) { i in
                Circle().fill(i < tier ? Accent.lit(colour) : Color.white.opacity(0.22)).frame(width: 7, height: 7)
            }
        }
    }
}

/// A round icon key (v1.9 item 1): stroked, filled in the title's colour when on.
struct IconKey: Identifiable {
    let id: String
    let symbol: String
    let on: Bool
    let action: () -> Void
}

/// The panel's rows: the recommended source first, then the next few, then the full list.
private struct PanelRows: View {
    @ObservedObject var model: SourcesModel
    var focus: FocusState<TitleView.Spot?>.Binding
    let all: () -> Void

    var body: some View {
        let rows = Array(model.rows.prefix(5))
        if model.loading && rows.isEmpty {
            Text("Finding sources").font(.system(size: 22, weight: .medium)).foregroundStyle(V1.ink2).padding(.vertical, 18)
        }
        ForEach(Array(rows.enumerated()), id: \.element.id) { i, t in
            Button { Task { _ = await model.get(t) } } label: {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ReleaseName.readable(t.name)).font(.system(size: 22, weight: .semibold)).lineLimit(1)
                        Text([t.quality, t.size, t.id == model.recommendedID ? "Recommended" : nil].compactMap { $0 }.joined(separator: "  ·  "))
                            .font(.system(size: 19, weight: .medium)).foregroundStyle(V1.ink2)
                    }
                    Spacer(minLength: 0)
                    switch model.phases[t.id] ?? .idle {
                    case .working: ProgressView().scaleEffect(0.8)
                    case .done: Image(systemName: "checkmark").font(.system(size: 22, weight: .semibold))
                    case .failed: Image(systemName: "exclamationmark.triangle").font(.system(size: 22))
                    case .idle: EmptyView()
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .buttonStyle(V1RowPress())
            .focused(focus, equals: .source(i))
        }
        Button(action: all) {
            Text("All sources").font(.system(size: 22, weight: .semibold)).padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(V1RowPress())
        .focused(focus, equals: .all)
    }
}

extension View {
    /// A glass key. On tvOS 26 it is Apple's own glass button (`.glassProminent` tinted with the art colour for
    /// the primary, `.glass` for the rest), so focus is the system's real lift, light and specular, not painted
    /// on. Before 26 it falls back to the hand-drawn style below.
    @ViewBuilder
    func v1Key(primary: Bool, tint: Color, corner: CGFloat, id: String? = nil, in ns: Namespace.ID? = nil) -> some View {
        if #available(tvOS 26.0, *) {
            // spec v1.3 / v1.7 item 13 (Adam, 2026-12-13: "more glassy"): clear Liquid Glass on the black floor, the
            // primary tinted with the logo's deep colour at full strength, 17 pt corners (14 on the phone)
            // the morph id goes on the glass itself, inside the style: on the button it grew on focus and shifted the icon
            self.buttonStyle(ClearGlassKey(fill: primary ? Accent.key(for: tint) : nil, corner: corner, id: id, ns: ns))
        } else {
            self.buttonStyle(V1KeyPress(solid: primary ? Accent.key(for: tint) : V1.ink))
                .v1Glass(tint: primary ? Accent.key(for: tint).opacity(0.7) : nil, corner: corner, id: id, in: ns)
        }
    }
}

/// The key itself: clear glass, the label always white. Focus is the focus engine's lift (1.06) and the glass
/// brightening a little (the fill lifted 7% toward white, v1.7 item 13), never a solid platter, ring or glow.
@available(tvOS 26.0, *)
struct ClearGlassKey: ButtonStyle {
    var fill: Color?
    var corner: CGFloat = 17
    var id: String? = nil
    var ns: Namespace.ID? = nil
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, fill: fill, corner: corner, id: id, ns: ns) }
    // a key inside a glass container (Sources) does not scale itself: the container stretched the glass when it did,
    // so its row lifts it instead
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let fill: Color?, corner: CGFloat
        let id: String?, ns: Namespace.ID?
        @Environment(\.isFocused) private var focused
        var body: some View {
            let tint: Color = fill.map { focused ? $0.mix(with: .white, by: 0.07) : $0 } ?? Color.white.opacity(focused ? 0.16 : 0)
            let glass = configuration.label
                .foregroundStyle(.white)
                .glassEffect(.clear.tint(tint).interactive(), in: .rect(cornerRadius: corner))
            Group { if let id, let ns { glass.glassEffectID(id, in: ns) } else { glass } }
                .scaleEffect(id != nil ? 1 : configuration.isPressed ? 0.97 : focused ? 1.06 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.75), value: focused)
                .animation(.spring(response: 0.2, dampingFraction: 0.8), value: configuration.isPressed)
        }
    }
}

/// A key's label colour, following focus: white on the glass, dark on the lit focused key. tvOS glass buttons
/// would otherwise paint the label in the tint.
private struct KeyInk: ViewModifier {
    @Environment(\.isFocused) private var focused
    func body(content: Content) -> some View {
        // on clear glass (tvOS 26) the words stay white in focus too; the old solid key needed a dark label
        if #available(tvOS 26.0, *) { content.foregroundStyle(Color.white) } else { content.foregroundStyle(focused ? Color.black : Color.white) }
    }
}
extension View { func keyInk() -> some View { modifier(KeyInk()) } }

/// Focus for a glass key (v1.1 item 8): unfocused it is glass; focused it turns solid (the art colour for the
/// primary, ink for the rest) with a dark label, scales 1.1 and lifts. No platter, no glow.
struct V1KeyPress: ButtonStyle {
    var solid: Color = V1.ink
    var corner: CGFloat = 21
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, solid: solid, corner: corner) }
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let solid: Color
        let corner: CGFloat
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : Color.white)
                .background {
                    // mostly solid, so focus reads across the room, but the glass still shows through and keeps
                    // its sheen along the top edge
                    let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
                    ZStack {
                        shape.fill(solid.opacity(0.78))
                        shape.fill(LinearGradient(colors: [.white.opacity(0.28), .clear], startPoint: .top, endPoint: .center))
                        shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
                    }
                    .opacity(focused ? 1 : 0)
                }
                .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 16, y: 10)
                .scaleEffect(configuration.isPressed ? 1.04 : (focused ? 1.1 : 1))
                .animation(V1.spatial, value: focused)
                .animation(V1.fade, value: configuration.isPressed)
        }
    }
}

/// A row in a glass panel: focus shows as a soft white fill, never a glow.
struct V1RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(focused ? 0.14 : 0)))
                .scaleEffect(focused ? 1.02 : 1)
                .animation(V1.fade, value: focused)
        }
    }
}

/// Native Liquid Glass on tvOS 26 (v1.3: no imitation glass). Before 26 it falls back to a material.
struct V1GlassContainer<C: View>: View {
    @ViewBuilder let content: () -> C
    var body: some View {
        if #available(tvOS 26.0, iOS 26.0, *) { GlassEffectContainer(spacing: 0) { content() } } else { content() }
    }
}

extension View {
    @ViewBuilder
    func v1Glass(tint: Color?, corner: CGFloat, clear: Bool = true, id: String? = nil, in ns: Namespace.ID? = nil) -> some View {
        if #available(tvOS 26.0, iOS 26.0, *) {
            let base: Glass = clear ? .clear : .regular
            let g = (tint.map { base.tint($0) } ?? base).interactive()
            if let id, let ns {
                self.glassEffect(g, in: .rect(cornerRadius: corner)).glassEffectID(id, in: ns)
            } else {
                self.glassEffect(g, in: .rect(cornerRadius: corner))
            }
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
                .background((tint ?? .clear), in: RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
    }
}

/// A card press with no system focus platter (the white box); focus is drawn by the card itself.
struct V1CardPress: ButtonStyle {
    var hold: HoldFlag?
    var onHold: (() -> Void)?
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, hold: hold, onHold: onHold) }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let hold: HoldFlag?
        let onHold: (() -> Void)?
        @State private var timer: Task<Void, Never>?
        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.97 : 1).animation(V1.fade, value: configuration.isPressed)
                .onChange(of: configuration.isPressed) { _, down in
                    timer?.cancel()
                    guard down, let onHold, let hold else { return }
                    hold.held = false
                    timer = Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        guard !Task.isCancelled else { return }
                        hold.held = true
                        onHold()
                    }
                }
        }
    }
}

/// Shared between a card's press timer and its action, so the release after a hold does not also play.
final class HoldFlag { var held = false }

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

/// Lays a view out at the screen's size and cancels wherever its parent put it, so it always covers the screen.
struct PinToScreen: ViewModifier {
    @State private var origin: CGPoint = .zero
    func body(content: Content) -> some View {
        let screen = UIScreen.main.bounds.size
        ZStack(alignment: .topLeading) {
            // measured on a sibling that does not move, so the correction never feeds back into itself
            Color.clear
                .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
            content
                .frame(width: screen.width, height: screen.height, alignment: .topLeading)
                .offset(x: -origin.x, y: -origin.y)
        }
        .ignoresSafeArea()
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
