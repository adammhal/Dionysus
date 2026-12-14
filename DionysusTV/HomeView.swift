import SwiftUI

// Home, rebuilt to the consolidated spec (outputs/plans/dionysus/2026-12-13-dionysus-home-spec.md, board r28-title-v2).
// Phase 1: the hero and the rows. Navigation (the endless loop, the sidebar, the glass hold menu), the Home dots and
// the Form opening follow in later phases.

/// One Continue Watching or New Episodes entry: a title, and where to pick it up.
struct ContinueEntry: Identifiable, Codable {
    let id: String
    let item: MediaItem
    let season: Int?
    let episode: Int?
    let progress: Double
    let minutesLeft: Int?
    var episodeName: String? = nil
    var isEpisode: Bool { season != nil && episode != nil }
    var episodeLine: String? {
        guard let s = season, let e = episode else { return nil }
        return "S\(s) · E\(e)"
    }
}

struct HomeRow: Identifiable, Codable {
    enum Shape: String, Codable { case portrait, landscape, top10, collection }
    let id: String
    let title: String
    let shape: Shape
    let items: [MediaItem]
    /// Landscape rows (Continue Watching, New Episodes) carry their episodes.
    var entries: [ContinueEntry] = []
    /// The Collections row: one card per collection.
    var collections: [HomeCollection] = []
}

struct HomeCollection: Identifiable, Codable {
    let id: Int
    let name: String
    let poster: String?
    let films: [MediaItem]
}

/// Decoded from GET /api/v1/sync/continue.
private struct SyncContinueResponse: Decodable {
    struct Item: Decodable {
        let tmdb_id: Int
        let media_type: String
        let season: Int?
        let episode: Int?
        let position_s: Double?
        let duration_s: Double?
    }
    let items: [Item]
}

@MainActor
final class HomeModel: ObservableObject {
    /// One Home for the Home, Movies and Shows tabs: each had its own and the whole load ran three times.
    static let shared = HomeModel()
    @Published var continueItems: [ContinueEntry] = []
    @Published var rows: [HomeRow] = []
    @Published var error: Error?
    @Published var loaded = false
    /// The server has not answered for a while: it is waking (Railway sleeps it when idle).
    @Published var serverWaking = false

    private struct Snapshot: Codable { let rows: [HomeRow]; let continueItems: [ContinueEntry]; let at: Date }
    private static let snapURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("home-v1.json")
    private var lastLoad = Date.distantPast

    /// Home as it was last time, on screen at once; the fresh rows replace it when they arrive.
    init() {
        if let d = try? Data(contentsOf: Self.snapURL), let s = try? JSONDecoder().decode(Snapshot.self, from: d) {
            rows = s.rows; continueItems = s.continueItems; loaded = true
        }
    }
    private func save() {
        let s = Snapshot(rows: rows, continueItems: continueItems, at: Date())
        let url = Self.snapURL
        Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) } }
    }

    /// Loads once per launch (and again if it is old), however many tabs ask. The work is its own task: a tab
    /// that goes away must not cancel it for the others (it did, and Home came up empty).
    private var loadTask: Task<Void, Never>?
    func load() async {
        if let t = loadTask { await t.value; return }
        guard Date().timeIntervalSince(lastLoad) > 300 else { return }
        let t = Task { @MainActor [weak self] in
            guard let self else { return }
            let t0 = Date()
            await self.fetch()
            log("home: \(self.rows.count) rows in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
            self.lastLoad = Date()
            if !self.rows.isEmpty { self.save() }
            self.loadTask = nil
        }
        loadTask = t
        await t.value
    }

    private static let syncURL = URL(string: "https://dionysus-server-py-production.up.railway.app/api/v1/sync/continue?limit=20")!
    private static let collectionNames = ["The Dark Knight Collection", "Dune Collection", "Star Wars Collection", "The Lord of the Rings Collection",
                                          "Jurassic Park Collection", "Spider-Man (Avengers) Collection", "John Wick Collection", "Mission: Impossible Collection"]

    /// Show themes, three a day.
    private static let showThemes: [(String, String)] = [
        ("Binge-Worthy Dramas", "with_genres=18&sort_by=popularity.desc&vote_count.gte=500&vote_average.gte=7.5"),
        ("Crime and Mystery", "with_genres=80%7C9648&sort_by=popularity.desc&vote_count.gte=300"),
        ("Comfort Comedies", "with_genres=35&sort_by=popularity.desc&vote_count.gte=400&vote_average.gte=7"),
        ("Sci-Fi and Fantasy Worlds", "with_genres=10765&sort_by=vote_average.desc&vote_count.gte=800"),
        ("Short Seasons", "with_type=2&sort_by=popularity.desc&vote_count.gte=300"),
        ("Animated Series", "with_genres=16&sort_by=vote_average.desc&vote_count.gte=600"),
        ("Docuseries", "with_genres=99&sort_by=popularity.desc&vote_count.gte=100"),
    ]

    /// Themed rows: moods and angles. Nine a day, rotating daily (spec §3.9).
    private static let themes: [(String, String)] = [
        ("Late-Night Thrillers", "with_genres=53&sort_by=vote_average.desc&vote_count.gte=500"),
        ("Heists", "with_keywords=10051&sort_by=popularity.desc&vote_count.gte=200"),
        ("Under 100 Minutes", "with_runtime.lte=100&sort_by=popularity.desc&vote_count.gte=200"),
        ("Hidden Gems", "sort_by=vote_average.desc&vote_count.gte=300&vote_count.lte=2000"),
        ("Mind-Benders", "with_genres=878&sort_by=vote_average.desc&vote_count.gte=800"),
        ("'90s Classics", "primary_release_date.gte=1990-01-01&primary_release_date.lte=1999-12-31&vote_average.gte=7&sort_by=popularity.desc"),
        ("Feel-Good Comedies", "with_genres=35&sort_by=popularity.desc&vote_count.gte=500&vote_average.gte=6.8"),
        ("Animated Worlds", "with_genres=16&sort_by=vote_average.desc&vote_count.gte=1000"),
        ("Edge-of-Your-Seat Action", "with_genres=28&sort_by=popularity.desc&vote_count.gte=800"),
        ("True Stories", "with_genres=36&sort_by=popularity.desc&vote_count.gte=300"),
        ("Slow-Burn Horror", "with_genres=27&sort_by=vote_average.desc&vote_count.gte=600"),
        ("Big-Screen Epics", "with_runtime.gte=150&sort_by=vote_average.desc&vote_count.gte=1500"),
    ]

    private func fetch() async {
        let api = APIService.shared
        async let trendingMovies = try? api.fetchMovies(from: "/trending/movie/week")
        async let trendingShows = try? api.fetchTVShows(from: "/trending/tv/week")
        async let trakt: Void = TraktDiscover.shared.refresh()
        async let cw = loadContinue()
        let tm = await trendingMovies ?? []
        let ts = await trendingShows ?? []
        _ = await trakt
        let cont = await cw
        continueItems = cont

        let day = Int(Date().timeIntervalSince1970 / 86_400)
        // all at once, kept in their order
        let picks = (0..<9).map { Self.themes[(day + $0) % Self.themes.count] }
        let found = await withTaskGroup(of: (Int, [Movie]).self) { g in
            for (i, t) in picks.enumerated() { g.addTask { (i, (try? await api.discoverMovies(t.1)) ?? []) } }
            var r: [Int: [Movie]] = [:]
            for await (i, m) in g { r[i] = m }
            return r
        }
        var themed: [HomeRow] = []
        for (i, t) in picks.enumerated() {
            if let movies = found[i], !movies.isEmpty {
                themed.append(HomeRow(id: "theme-\(t.0)", title: t.0, shape: .portrait, items: movies.map(MediaItem.movie)))
            }
        }
        // shows too (Home had none outside For You and New Episodes): three show themes a day, one after every
        // second film theme
        let showPicks = (0..<3).map { Self.showThemes[(day + $0) % Self.showThemes.count] }
        let showFound = await withTaskGroup(of: (Int, [TVShow]).self) { g in
            for (i, t) in showPicks.enumerated() { g.addTask { (i, (try? await api.discoverShows(t.1)) ?? []) } }
            var r: [Int: [TVShow]] = [:]
            for await (i, m) in g { r[i] = m }
            return r
        }
        for (i, t) in showPicks.enumerated().reversed() {
            guard let shows = showFound[i], !shows.isEmpty else { continue }
            themed.insert(HomeRow(id: "show-theme-\(t.0)", title: t.0, shape: .portrait, items: shows.map(MediaItem.tvShow)), at: min(themed.count, 2 + i * 3))
        }
        // Because You Watched, from Trakt movie history, as one of the themed rows
        let history = await TraktService.shared.fetchHistory("movies", limit: 30)
        var seenIDs = Set<Int>()
        let watchedMovieIDs = history.compactMap { $0.movie?.ids.tmdb }.filter { seenIDs.insert($0).inserted }
        if let seed = watchedMovieIDs.first, let seedTitle = history.first(where: { $0.movie?.ids.tmdb == seed })?.movie?.title,
           let recs = try? await api.recommendations(movieID: seed), !recs.isEmpty {
            themed.insert(HomeRow(id: "because", title: "Because You Watched \(seedTitle)", shape: .portrait, items: recs.prefix(20).map(MediaItem.movie)), at: min(1, themed.count))
        }

        let names = Self.collectionNames
        let colFound = await withTaskGroup(of: (Int, HomeCollection?).self) { g in
            for (i, name) in names.enumerated() {
                g.addTask {
                    guard let hit = try? await api.searchCollections(name).first, let d = try? await api.fetchCollection(id: hit.id), d.parts.count > 1 else { return (i, nil) }
                    let films = d.parts.sorted { ($0.releaseDate ?? "") < ($1.releaseDate ?? "") }.map(MediaItem.movie)
                    return (i, HomeCollection(id: d.id, name: d.name, poster: d.poster_path, films: films))
                }
            }
            var r: [Int: HomeCollection] = [:]
            for await (i, c) in g { if let c { r[i] = c } }
            return r
        }
        let cols = names.indices.compactMap { colFound[$0] }

        let againIDs = Array(watchedMovieIDs.prefix(14))
        let againFound = await withTaskGroup(of: (Int, Movie?).self) { g in
            for (i, id) in againIDs.enumerated() { g.addTask { (i, try? await api.fetchMovie(id: id)) } }
            var r: [Int: Movie] = [:]
            for await (i, m) in g { if let m { r[i] = m } }
            return r
        }
        let again: [MediaItem] = againIDs.indices.compactMap { againFound[$0].map(MediaItem.movie) }

        // spec §3.9: Continue Watching, New Episodes, Top 10, For You, three themed, Watchlist, three themed,
        // Collections, three themed, Watch Again
        var out: [HomeRow] = []
        if !cont.isEmpty { out.append(HomeRow(id: "continue", title: "Continue Watching", shape: .landscape, items: cont.map(\.item), entries: cont)) }
        let fresh = await newEpisodes()
        if !fresh.isEmpty { out.append(HomeRow(id: "new", title: "New Episodes", shape: .landscape, items: fresh.map(\.item), entries: fresh)) }
        if !tm.isEmpty { out.append(HomeRow(id: "top10", title: "Top 10 This Week", shape: .top10, items: tm.prefix(10).map(MediaItem.movie))) }
        if !ts.isEmpty { out.append(HomeRow(id: "top10-shows", title: "Top 10 Shows This Week", shape: .top10, items: ts.prefix(10).map(MediaItem.tvShow))) }
        let forYou = TraktDiscover.shared.recommended
        if !forYou.isEmpty { out.append(HomeRow(id: "foryou", title: "For You", shape: .portrait, items: forYou)) }
        out += themed.prefix(3)
        let wl = TraktDiscover.shared.watchlist
        if !wl.isEmpty { out.append(HomeRow(id: "watchlist", title: "Watchlist", shape: .portrait, items: wl)) }
        out += themed.dropFirst(3).prefix(3)
        if !cols.isEmpty { out.append(HomeRow(id: "collections", title: "Collections", shape: .collection, items: cols.compactMap(\.films.first), collections: cols)) }
        out += themed.dropFirst(6).prefix(3)
        if !again.isEmpty { out.append(HomeRow(id: "again", title: "Watch Again", shape: .portrait, items: again)) }
        out += themed.dropFirst(9)
        rows = out
        error = nil
        loaded = true
    }

    /// New Episodes (spec §3.6): only shows Adam is watching, whose latest aired episode is recent and unwatched.
    private func newEpisodes() async -> [ContinueEntry] {
        var out: [ContinueEntry] = []
        let cutoff = Date().addingTimeInterval(-21 * 86_400)
        for u in TraktDiscover.shared.upNext {
            guard let air = try? await APIService.shared.fetchShowAiring(id: u.show.id), let last = air.last_episode_to_air,
                  let d = ReleaseStatus.day(last.air_date), d >= cutoff, d <= Date(),
                  (u.season, u.number) <= (last.season_number, last.episode_number) else { continue }
            out.append(ContinueEntry(id: "new-\(u.show.key)-\(u.season)-\(u.number)", item: u.show, season: u.season, episode: u.number,
                                     progress: 0, minutesLeft: nil, episodeName: u.title))
        }
        return out
    }

    /// Server first. If it is empty or fails, Trakt shows give the next episode after the last one watched.
    private func loadContinue() async -> [ContinueEntry] {
        var out: [ContinueEntry] = []
        let token = Secrets.syncToken
        if !token.isEmpty {
            var request = URLRequest(url: Self.syncURL, timeoutInterval: 45)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            // a sleeping server takes 10 to 20 s to answer its first call: after 2 s, Home says it is waking
            let waking = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                withAnimation(V1.fade) { self?.serverWaking = true }
            }
            let answer = try? await URLSession.shared.data(for: request)
            waking.cancel()
            if serverWaking { withAnimation(V1.fade) { serverWaking = false } }
            if let (data, response) = answer,
               (response as? HTTPURLResponse)?.statusCode == 200,
               let decoded = try? JSONDecoder().decode(SyncContinueResponse.self, from: data) {
                let items = decoded.items
                let built = await withTaskGroup(of: (Int, ContinueEntry?).self) { g in
                    for (i, entry) in items.enumerated() {
                        g.addTask {
                            let item: MediaItem?
                            if entry.media_type == "tv" {
                                item = (try? await APIService.shared.fetchTVShow(id: entry.tmdb_id)).map(MediaItem.tvShow)
                            } else {
                                item = (try? await APIService.shared.fetchMovie(id: entry.tmdb_id)).map(MediaItem.movie)
                            }
                            guard let item else { return (i, nil) }
                            let pos = entry.position_s ?? 0, dur = entry.duration_s ?? 0
                            var name: String?
                            if let s = entry.season, let e = entry.episode {
                                name = (try? await APIService.shared.fetchSeasonDetails(tvShowId: entry.tmdb_id, seasonNumber: s))?.episodes.first { $0.episodeNumber == e }?.name
                            }
                            return (i, ContinueEntry(id: item.key + "-\(entry.season ?? 0)-\(entry.episode ?? 0)", item: item,
                                                     season: entry.season, episode: entry.episode,
                                                     progress: dur > 0 ? min(1, pos / dur) : 0,
                                                     minutesLeft: dur > pos ? Int((dur - pos) / 60) : nil, episodeName: name))
                        }
                    }
                    var r: [Int: ContinueEntry] = [:]
                    for await (i, e) in g { if let e { r[i] = e } }
                    return r
                }
                out = items.indices.compactMap { built[$0] }
            }
        }
        if !out.isEmpty { return out }
        // Trakt fallback: up next per show
        for u in TraktDiscover.shared.upNext.prefix(8) {
            out.append(ContinueEntry(id: "tv-\(u.show.id)-\(u.season)-\(u.number)", item: u.show, season: u.season, episode: u.number,
                                     progress: 0, minutesLeft: nil, episodeName: u.title))
        }
        return out
    }
}

// MARK: - Home

struct HomeView: View {
    enum Filter { case all, movies, shows }

    var filter: Filter = .all
    @ObservedObject private var model = HomeModel.shared
    @ObservedObject private var hidden = HiddenTitles.shared
    @EnvironmentObject private var router: TVRouter
    @State private var path = NavigationPath()
    /// 0 at the top; 1 once the rows have scrolled up past Continue Watching (the hero lifts away).
    /// What changes as focus and scroll move, kept out of HomeView's own state: as @State, every focus move and
    /// every scroll frame rebuilt all the rows (the lag when flying through them). Only the hero, the row titles and
    /// the field watch it.
    @State private var hf = HomeFocus()
    @State private var form = FormState.shared
    @State private var scroll = ScrollPosition()
    /// The hero follows the focused Continue Watching card (spec §2.1).

    @FocusState private var focus: String?
    /// The hold menu: the title, the card's frame, and its episode (spec §4.4).
    @State private var menu: (item: MediaItem, frame: CGRect, entry: ContinueEntry?)?
    @State private var rowsAlpha = 1.0
    /// The endless loop (spec §4.1): the rows come round again, as one scroll.
    private let copies = 6
    /// The dots on Home (spec §5): the focused card's rect, the quiet zones and the people mask, read every frame.
    @State private var stage: FieldStage = { let s = FieldStage(); s.settled = true; s.name = "home"; return s }()


    private func visible(_ item: MediaItem) -> Bool {
        if hidden.keys.contains(item.key) { return false }
        switch filter {
        case .all: return true
        case .movies: return !item.isShow
        case .shows: return item.isShow
        }
    }
    private var rows: [HomeRow] {
        model.rows.compactMap { row in
            var r = row
            // a title with no art at all is left out (a card with only its name reads as broken)
            let art: (MediaItem) -> Bool = row.shape == .landscape ? { $0.backdropPath != nil || $0.posterPath != nil } : { $0.posterPath != nil }
            r = HomeRow(id: row.id, title: row.title, shape: row.shape, items: row.items.filter { visible($0) && art($0) },
                        entries: row.entries.filter { visible($0.item) && art($0.item) },
                        collections: filter == .shows ? [] : row.collections)
            let empty = r.shape == .collection ? r.collections.isEmpty : r.shape == .landscape ? r.entries.isEmpty : r.items.isEmpty
            return empty ? nil : r
        }
    }
    private var continueEntries: [ContinueEntry] { model.continueItems.filter { visible($0.item) } }


    private var firstCW: String? {
        rows.first.flatMap { r in r.shape == .landscape ? r.entries.first.map { HomeShelf.fid(0, r.id, $0.id) } : r.items.first.map { HomeShelf.fid(0, r.id, $0.key) } }
    }
    private var atHero: Bool { focus == nil || focus == "hero" }

    private func backToTop() {
        guard let top = firstCW else { return }
        if focus == top { focus = "hero"; return }
        let far = !(focus?.hasPrefix("0|") ?? true) || (hf.row.map { r in rows.firstIndex { "0|\($0.id)" == r } ?? 0 } ?? 0) > 2
        if far {
            // the long way round: the rows fade out, the scroll goes home, they fade back in at the top
            withAnimation(.easeIn(duration: 0.17)) { rowsAlpha = 0 }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(170))
                scroll.scrollTo(edge: .top); focus = top
                withAnimation(.easeOut(duration: 0.22)) { rowsAlpha = 1 }
            }
        } else { withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { scroll.scrollTo(edge: .top); focus = top } }
    }

    @ViewBuilder private func holdMenu(_ m: (item: MediaItem, frame: CGRect, entry: ContinueEntry?)) -> some View {
        HoldMenu(item: m.item, entry: m.entry, focus: $focus, close: { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { menu = nil } })
            .position(x: min(max(m.frame.midX, 190), 1730), y: max(120, m.frame.minY - 110))
            .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
    }

    @ViewBuilder private func shelves(_ copy: Int) -> some View {
        ForEach(rows) { row in
            let rid = "\(copy)|\(row.id)"
            HomeShelf(row: row, hf: hf, rid: rid, copy: copy, focus: $focus,
                      onFocusEntry: { [hf] e in if row.id == "continue", copy == 0 { hf.heroID = e.id }; hf.row = rid; hf.focusArt(e.item) },
                      onFocusRow: { [hf] in hf.row = rid },
                      onFocusItem: { [hf] in hf.focusArt($0) },
                      onHold: { item, frame, e in withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) { menu = (item, frame, e) } })
                .equatable()
                .id(rid)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack(alignment: .topLeading) {
                V1.page.ignoresSafeArea()
                HeroBackdropLayer(hf: hf, entries: continueEntries, stage: stage)
                HomeFieldLayer(hf: hf, entries: continueEntries, stage: stage)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        // the hero's fixed slots (spec §2.3): the keys are the only focusable part
                        HeroBlockLayer(hf: hf, entries: continueEntries, focus: $focus)
                        // the first pass of rows is built whole (a lazy stack had not made the next rows yet, so holding
                        // Down stopped after about three); the passes after it stay lazy
                        VStack(alignment: .leading, spacing: 46) { shelves(0) }
                            .opacity(rowsAlpha)
                            .disabled(menu != nil)
                        LazyVStack(alignment: .leading, spacing: 46) {
                            ForEach(1..<copies, id: \.self) { copy in
                                shelves(copy)
                            }
                        }
                        .padding(.top, 46)
                        .padding(.bottom, 120)
                        .opacity(rowsAlpha)
                        .disabled(menu != nil)
                    }
                }
                .scrollClipDisabled()
                .scrollPosition($scroll)
                // Back (spec §4.1): from anywhere in the rows, to the top Continue Watching (the long way round blinks);
                // from there to the hero; from the hero, the sidebar
                .onExitCommand(perform: menu != nil ? { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { menu = nil } }
                               : atHero ? nil : { backToTop() })
                .onScrollGeometryChange(for: Double.self) { g in let d = Double(min(1, max(0, (g.contentOffset.y + g.contentInsets.top - 180) / 260))); return (d * 20).rounded() / 20 } action: { [hf] _, v in
                    if hf.depth != v { hf.depth = v }
                }
            }
            .overlay(alignment: .topLeading) { if let m = menu { holdMenu(m) } }
            // a closing title gives focus back to the card it came out of (it fell to Continue Watching, and for a
            // moment nothing had focus and the remote did nothing), unless an arrow has already moved on
            .onChange(of: form.phase) { _, ph in
                guard ph == .closing, let fid = form.hiddenFid else { return }
                Task { @MainActor in
                    for wait in [16, 90, 250] {
                        try? await Task.sleep(for: .milliseconds(wait))
                        guard form.cut == nil, form.phase == .closing || form.phase == .idle else { return }
                        if focus != fid { focus = fid }
                    }
                }
            }
            // the server is asleep and waking (Railway idles it): a status, never a blank screen
            .overlay(alignment: .topTrailing) {
                if model.serverWaking { ServerWaking().padding(.top, 50).padding(.trailing, 80).transition(.opacity.combined(with: .offset(y: -12))) }
            }
            .environment(\.homeStage, stage)

            .ignoresSafeArea()
            .navigationDestination(for: MediaItem.self) { TitleView(item: $0) }
            .task {
                Stall.watch()
                await model.load()
                // every picture on Home fetched and decoded in the background, nearest rows first (kept on disk)
                ArtMemo.warm(model.rows.flatMap { row -> [URL] in
                    switch row.shape {
                    case .landscape: return row.entries.compactMap { tmdbURL($0.item.backdropPath, "w780") }
                    case .collection: return row.collections.flatMap { c in [tmdbURL(c.poster ?? c.films.first?.posterPath, "w342")] + c.films.prefix(2).map { tmdbURL($0.posterPath, "w342") } }.compactMap { $0 }
                    default: return row.items.compactMap { tmdbURL($0.posterPath, "w500") }
                    }
                })
                // every colour resolved before it draws (spec §1.4)
                for e in model.continueItems.prefix(8) { _ = await Accent.of(e.item); _ = await Accent.ofArt(e.item) }
                #if DEBUG
                if let y = router.homeScrollY { scroll.scrollTo(y: y) }
                #endif
            }
        }
    }
}

// MARK: - The hero (spec §2)

/// The backdrop at the right, 1560 x 880, under two fades; it crossfades 220 ms after the words.
private struct HeroBackdrop: View {
    let item: MediaItem
    @State private var shown: MediaItem?
    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let s = shown {
                Art(url: tmdbURL(s.backdropPath ?? s.posterPath, "original"))
                    .frame(width: 1560, height: 880).clipped()
                    .id(s.key)
                    .transition(.opacity)
            }
            LinearGradient(stops: [.init(color: V1.page, location: 0), .init(color: V1.page.opacity(0.86), location: 0.24),
                                   .init(color: V1.page.opacity(0.25), location: 0.58), .init(color: V1.page.opacity(0), location: 1)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: 1560, height: 880)
            LinearGradient(stops: [.init(color: V1.page, location: 0), .init(color: V1.page.opacity(0.75), location: 0.22),
                                   .init(color: V1.page.opacity(0), location: 0.55)],
                           startPoint: .bottom, endPoint: .top)
                .frame(width: 1560, height: 880)
        }
        .frame(width: 1920, height: 1080, alignment: .topTrailing)
        .allowsHitTesting(false)
        .task(id: item.key) {
            if shown == nil { shown = item; return }
            try? await Task.sleep(for: .milliseconds(220))
            withAnimation(.easeInOut(duration: 0.6)) { shown = item }
        }
    }
}

/// Logo, episode line, progress and two keys, each in a fixed slot: changing show moves nothing.
private struct HeroBlock: View {
    let entry: ContinueEntry?
    var focus: FocusState<String?>.Binding
    @EnvironmentObject private var router: TVRouter
    @State private var tint = Theme.lamp
    @State private var dot = Theme.lamp
    @State private var genres: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // logo slot, 560 x 180, bottom-aligned
            ZStack(alignment: .bottomLeading) {
                if let e = entry { HeroLogo(item: e.item).id(e.item.key).transition(.opacity) }
            }
            .frame(width: 560, height: 180, alignment: .bottomLeading)
            .quietZone("hero|logo")
            .padding(.bottom, 26)
            // episode line, 36 tall
            ZStack(alignment: .leading) {
                if let e = entry {
                    HStack(spacing: 12) {
                        if let line = e.episodeLine {
                            Text(line).foregroundStyle(tint)
                            if let n = e.episodeName { Text(n).foregroundStyle(V1.ink) }
                        } else {
                            Text(e.item.year).foregroundStyle(tint)
                            Text(genres.prefix(2).joined(separator: " · ")).foregroundStyle(V1.ink2)
                        }
                    }
                    .font(.system(size: 26, weight: .semibold)).lineLimit(1)
                    .id(e.id).transition(.opacity)
                }
            }
            .frame(width: 760, height: 36, alignment: .leading)
            .quietZone("hero|line")
            // progress
            HStack(spacing: 22) {
                DotBar(progress: entry?.progress ?? 0, art: dot, width: 300)
                    .animation(.timingCurve(0.215, 0.61, 0.355, 1, duration: 0.56), value: entry?.progress ?? 0)
                ZStack(alignment: .leading) {
                    if let e = entry, let m = e.minutesLeft {
                        Text("\(m) min left").font(.system(size: 20, weight: .semibold)).foregroundStyle(V1.ink2)
                            .id(e.id).transition(.opacity)
                    }
                }
                .frame(width: 200, alignment: .leading)
            }
            .frame(height: 20)
            .quietZone("hero|progress")
            .padding(.top, 16)
            .opacity(entry == nil ? 0 : 1)
            // keys, fixed slots (R28 will change the title page keys; these stay in their slots for the hand-off)
            HStack(spacing: 16) {
                Button { resume() } label: {
                    Label("Resume", systemImage: "play.fill").font(.system(size: 25, weight: .semibold)).keyInk()
                        .frame(width: 200, height: 66)
                }
                .v1Key(primary: true, tint: tint, corner: 18)
                .focused(focus, equals: "hero")
                // v1.9: the hero hands off into the title page's Play + Sources, so its second key is Sources
                Button { if let e = entry { router.openSources = SourcesRequest(item: e.item, season: e.season, episode: e.episode) } } label: {
                    Label("Sources", systemImage: "list.bullet").font(.system(size: 25, weight: .semibold)).keyInk()
                        .frame(width: 200, height: 66)
                }
                .v1Key(primary: false, tint: tint, corner: 18)
            }
            .quietZone("hero|keys")
            .padding(.top, 28)
            .opacity(entry == nil ? 0 : 1)
            .disabled(entry == nil)
        }
        .animation(.easeInOut(duration: 0.22), value: entry?.id)
        .padding(.leading, 120).padding(.top, 170)
        .frame(width: 1920, alignment: .topLeading)
        .focusSection()
        .task(id: entry?.id) {
            guard let e = entry else { return }
            tint = await Accent.of(e.item)
            dot = await Accent.ofArt(e.item)
            if !e.isEpisode { genres = await MediaDetailsService.shared.extras(for: e.item).genres }
        }
    }

    private func resume() {
        guard let e = entry else { return }
        router.play(PlayRequest(item: e.item, season: e.season, episode: e.episode), from: nil)
    }
}

/// Every logo gets the same visual area (spec §2.3): w = √(62000 · aspect), at most 180 tall and 560 wide.
/// A logo that fails shows the title as text, so the slot is never empty.
private struct HeroLogo: View {
    let item: MediaItem
    @State private var image: UIImage?
    @State private var failed = false
    var body: some View {
        // a ZStack with a clear base, not a Group: an empty Group has no view, so its task never ran (no logo)
        ZStack(alignment: .bottomLeading) {
            Color.clear.frame(width: 1, height: 1)
            if let image {
                let a = image.size.width / max(1, image.size.height)
                let w0 = sqrt(62000 * a), h0 = w0 / a
                let (w, h): (CGFloat, CGFloat) = h0 > 180 ? (180 * a, 180) : (w0, h0)
                let (fw, fh) = w > 560 ? (560, 560 / a) : (w, h)
                Image(uiImage: image).resizable().frame(width: fw, height: fh)
            } else if failed {
                Text(item.title).font(.system(size: 64, weight: .heavy)).foregroundStyle(V1.ink).lineLimit(2).minimumScaleFactor(0.6)
            }
        }
        .task(id: item.key) {
            guard let p = await MediaDetailsService.shared.extras(for: item).logoPath, let url = tmdbURL(p, "w500") else { failed = true; return }
            if let hit = ArtMemo.cache.object(forKey: url as NSURL) { image = hit; return }
            if let (d, _) = try? await URLSession.shared.data(from: url), let i = UIImage(data: d) { ArtMemo.cache.setObject(i, forKey: url as NSURL); image = i } else { failed = true }
        }
    }
}

/// A bar of dots: watched white mixed 25% toward the art's colour, unwatched the art's colour at .45. Animatable,
/// so a new show's progress glides along it, its head lifted a little while it moves.
struct DotBar: View, Animatable {
    var progress: Double
    let art: Color
    let width: CGFloat
    var step: CGFloat = 10
    var animatableData: Double { get { progress } set { progress = newValue } }
    var body: some View {
        Canvas { ctx, size in
            let n = max(2, Int(width / step))
            var lit = Path(), rest = Path()
            let head = progress * Double(n - 1)
            for i in 0..<n {
                let x = CGFloat(i) * (width - 4) / CGFloat(n - 1) + 2
                let d = Double(i) - head, hump = max(0, 1 - abs(d) / 2.2) * 2.2
                let r: CGFloat = Double(i) <= head ? 2.3 : 1.8
                let p = Path(ellipseIn: CGRect(x: x - r, y: size.height / 2 - r - CGFloat(hump), width: 2 * r, height: 2 * r))
                if Double(i) <= head { lit.addPath(p) } else { rest.addPath(p) }
            }
            ctx.fill(rest, with: .color(art.opacity(0.45)))
            ctx.fill(lit, with: .color(Accent.lit(art)))
        }
        .frame(width: width, height: 12)
    }
}

// MARK: - Rows (spec §3)

private struct HomeShelf: View, Equatable {
    /// A row is the same row while its id and its titles are: a focus move elsewhere skips it entirely.
    nonisolated static func == (a: HomeShelf, b: HomeShelf) -> Bool {
        MainActor.assumeIsolated { a.rid == b.rid && a.row.items.map(\.key) == b.row.items.map(\.key) && a.row.entries.map(\.id) == b.row.entries.map(\.id) && a.row.collections.map(\.id) == b.row.collections.map(\.id) }
    }
    let row: HomeRow
    let hf: HomeFocus
    let rid: String
    /// Which copy of the rows this is (the endless loop repeats them).
    let copy: Int
    var focus: FocusState<String?>.Binding
    let onFocusEntry: (ContinueEntry) -> Void
    let onFocusRow: () -> Void
    let onFocusItem: (MediaItem) -> Void
    let onHold: (MediaItem, CGRect, ContinueEntry?) -> Void
    @EnvironmentObject private var router: TVRouter
    @State private var hold = HoldFlag()
    static func fid(_ copy: Int, _ row: String, _ key: String) -> String { "\(copy)|\(row)|\(key)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            RowTitle(text: row.title, hf: hf, rid: rid)
                .quietZone("title|\(copy)|\(row.id)")
                .padding(.leading, 120)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: row.shape == .top10 ? 0 : 30) {
                    switch row.shape {
                    case .landscape:
                        ForEach(row.entries) { e in
                            Button { if !hold.held { open(e) } } label: { LandscapeCard(entry: e, isNew: row.id == "new") }
                                .buttonStyle(HomeCard(radius: 16, fid: Self.fid(copy, row.id, e.id), onFocus: { if $0 { onFocusEntry(e) } }))
                                .focused(focus, equals: Self.fid(copy, row.id, e.id))
                                .contextMenu { TitleMenu(item: e.item, entry: e) }
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    case .top10:
                        ForEach(Array(row.items.enumerated()), id: \.element.key) { i, item in
                            let lead = NumeralOutline.width("\(i + 1)", size: 200) - 34
                            Button { if !hold.held { router.openDetail = item } } label: { TopTenCard(rank: i + 1, item: item) }
                                .buttonStyle(HomeCard(radius: 16, scales: false, fid: Self.fid(copy, row.id, item.key),
                                                      onFocus: { if $0 { onFocusRow(); onFocusItem(item) } },
                                                      formArt: { CGRect(x: $0.minX + lead, y: $0.minY, width: 220, height: 330) }))
                                .focused(focus, equals: Self.fid(copy, row.id, item.key))
                                .contextMenu { TitleMenu(item: item) }
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    case .collection:
                        ForEach(row.collections) { c in
                            Button { if let f = c.films.first { router.openDetail = f } } label: { CascadeCard(collection: c) }
                                .buttonStyle(HomeCard(radius: 16, scales: false, fid: Self.fid(copy, row.id, String(c.id)), onFocus: { if $0 { onFocusRow(); if let f = c.films.first { onFocusItem(f) } } }))
                                .focused(focus, equals: Self.fid(copy, row.id, String(c.id)))
                                .contextMenu { if let f = c.films.first { TitleMenu(item: f) } }
                        }
                    case .portrait:
                        ForEach(row.items, id: \.key) { item in
                            Button { if !hold.held { router.openDetail = item } } label: { PortraitCard(item: item) }
                                .buttonStyle(HomeCard(radius: 16, scales: false, fid: Self.fid(copy, row.id, item.key),
                                                      onFocus: { if $0 { onFocusRow(); onFocusItem(item) } },
                                                      formArt: { CGRect(x: $0.minX, y: $0.minY, width: 220, height: 330) }))
                                .focused(focus, equals: Self.fid(copy, row.id, item.key))
                                .contextMenu { TitleMenu(item: item) }
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                }
                .padding(.horizontal, 120).padding(.vertical, 26)
            }
            .scrollClipDisabled()
        }
        .focusSection()
        // pictures download once the row is within about a screen (the first pass is built whole)
        .onScrollVisibilityChange(threshold: 0.001) { v in if v { near = true }; onScreen = v }
        .environment(\.artNear, near)
        .environment(\.rowOnScreen, onScreen)
    }
    @State private var near = false
    /// Only rows on screen report card rects to the field: all sixteen did it every scroll frame.
    @State private var onScreen = false

    /// Enter on an episode card plays it; on a film or a show it opens the title page (spec §4.3).
    private func open(_ e: ContinueEntry) {
        if e.isEpisode { router.play(PlayRequest(item: e.item, season: e.season, episode: e.episode), from: nil) }
        else { router.openDetail = e.item }
    }
}

/// Focus on a card: ×1.09 on a spring with a deeper shadow (spec §3.2). Cards that hold a caption scale their
/// picture themselves (`scales: false`), so the caption below does not grow with it.
private struct HomeCard: ButtonStyle {
    var radius: CGFloat = 16
    var scales = true
    /// The card's id for the field: its rect pushes the dots while it is focused, and is a quiet zone.
    var fid: String? = nil
    var hold: HoldFlag? = nil
    /// Held 480 ms (spec §4.4): the card's frame on screen, for the menu above it.
    var onHold: ((CGRect) -> Void)? = nil
    var onFocus: (Bool) -> Void = { _ in }
    /// Form: the part of the card a title opens out of.
    var formArt: ((CGRect) -> CGRect)? = nil
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, radius: radius, scales: scales, fid: fid, hold: hold, onHold: onHold, onFocus: onFocus, formArt: formArt) }
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let radius: CGFloat, scales: Bool
        let fid: String?
        let hold: HoldFlag?
        let onHold: ((CGRect) -> Void)?
        let onFocus: (Bool) -> Void
        let formArt: ((CGRect) -> CGRect)?
        @Environment(\.isFocused) private var focused
        @Environment(\.homeStage) private var stage
        @Environment(\.rowOnScreen) private var onScreen
        @State private var timer: Task<Void, Never>?
        @State private var frame = CGRect.zero
        var body: some View {
            configuration.label
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in
                    frame = f
                    guard let fid else { return }
                    if onScreen || focused { stage?.frames[fid] = f; stage?.text["card|" + fid] = f.insetBy(dx: -4, dy: -4) }
                    else if stage?.text["card|" + fid] != nil { stage?.frames[fid] = nil; stage?.text["card|" + fid] = nil }
                }
                .onDisappear { if let fid { stage?.frames[fid] = nil; stage?.text["card|" + fid] = nil } }
                .modifier(FormCard(fid: fid, focused: focused, whole: frame, art: formArt))
                .onChange(of: configuration.isPressed) { _, down in
                    timer?.cancel()
                    guard down, let onHold, let hold else { return }
                    hold.held = false
                    timer = Task {
                        try? await Task.sleep(for: .milliseconds(480))
                        guard !Task.isCancelled else { return }
                        hold.held = true
                        onHold(frame)
                    }
                }
                .environment(\.cardFocused, focused)
                .scaleEffect(scales ? (configuration.isPressed ? 1.04 : focused ? 1.09 : 1) : 1)
                // a blurred shadow on every card (about 40 on screen) was redrawn each scroll frame: only the focused one
                .shadow(color: .black.opacity(scales && focused ? 0.65 : 0), radius: 30, y: 28)
                .animation(.spring(response: 0.4, dampingFraction: 0.68), value: focused)
                .onChange(of: focused) { _, f in
                    onFocus(f)
                    if let fid { if f { stage?.focused = fid } else if stage?.focused == AnyHashable(fid) { stage?.focused = nil } }
                }
        }
    }
}

private struct CardFocusedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var cardFocused: Bool { get { self[CardFocusedKey.self] } set { self[CardFocusedKey.self] = newValue } } }

/// The picture part of a card, lifted on focus with its shadow.
private struct Lifted: ViewModifier {
    @Environment(\.cardFocused) private var focused
    var radius: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .scaleEffect(focused ? 1.09 : 1)
            .shadow(color: .black.opacity(focused ? 0.65 : 0), radius: 30, y: 28)
            .animation(.spring(response: 0.4, dampingFraction: 0.68), value: focused)
    }
}

/// Continue Watching and New Episodes: 400 x 225, the words on the picture over a dark fade. Continue Watching
/// has a dot bar on the picture and no time left; New Episodes has the New dot.
private struct LandscapeCard: View {
    let entry: ContinueEntry
    let isNew: Bool
    @State private var dot = Theme.lamp
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Art(url: tmdbURL(entry.item.backdropPath, "w780")).frame(width: 400, height: 225)
            LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                .frame(height: 225 - 44).frame(maxHeight: .infinity, alignment: .bottom)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.item.title).font(.system(size: 21, weight: .bold)).foregroundStyle(V1.ink).lineLimit(1)
                if let line = entry.episodeLine {
                    Text(line + (entry.episodeName.map { " " + $0 } ?? "")).font(.system(size: 17, weight: .medium)).foregroundStyle(V1.ink2).lineLimit(1)
                } else {
                    Text(entry.item.year).font(.system(size: 17, weight: .medium)).foregroundStyle(V1.ink2)
                }
                if !isNew { DotBar(progress: entry.progress, art: dot, width: 364, step: 9).padding(.top, 8) }
            }
            .padding(.horizontal, 18).padding(.bottom, 14)
            if isNew {
                Circle().fill(dot).frame(width: 10, height: 10)
                    .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
        .frame(width: 400, height: 225)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .task(id: entry.item.key) { dot = await Accent.ofArt(entry.item) }
    }
}

/// A poster, 220 x 330, with its watch mark; the caption shows only while it is focused (spec §3.2, 3.4).
private struct PortraitCard: View {
    let item: MediaItem
    @Environment(\.cardFocused) private var focused
    @State private var genres: [String] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PosterCard(item: item, width: 220).overlay(alignment: .bottom) { WatchMark(item: item, width: 220) }
                .modifier(Lifted())
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.system(size: 20, weight: .semibold)).foregroundStyle(V1.ink).lineLimit(1)
                Text(([item.year] + genres.prefix(2)).filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 17)).foregroundStyle(V1.ink2).lineLimit(1)
            }
            .frame(width: 240, alignment: .leading)
            .opacity(focused ? 1 : 0).offset(y: focused ? 8 : 0)
            .animation(.easeOut(duration: 0.25), value: focused)
        }
        .frame(height: 330 + 14 + 54, alignment: .top)
        .task(id: focused) { if focused, genres.isEmpty { genres = await MediaDetailsService.shared.extras(for: item).genres } }
    }
}

/// Top 10 (spec §3.7): a 200 px numeral beside the poster, the poster covering its right edge by 34 px; the
/// focused numeral takes the title's colour.
private struct TopTenCard: View {
    let rank: Int
    let item: MediaItem
    @Environment(\.cardFocused) private var focused
    @State private var tint = V1.ink
    var body: some View {
        let w = NumeralOutline.width("\(rank)", size: 200)
        // top-aligned: the numeral's 330 frame matches the poster's, so its foot is the poster's foot
        ZStack(alignment: .topLeading) {
            let fill = focused ? tint : V1.ink.opacity(0.4)
            // outlined, not filled (the board; Adam, 2026-12-13), its foot on the poster's foot so it never covers the
            // year and genres under the poster
            NumeralOutline(text: "\(rank)", size: 200)
                .stroke(fill, lineWidth: 6)
                .frame(width: w, height: NumeralOutline.height("\(rank)", size: 200))
                .frame(height: 330, alignment: .bottomLeading)
            .animation(.easeOut(duration: 0.25), value: focused)
            // the poster covers the numeral's right edge by 34 px (spec §3.7)
            PortraitCard(item: item).padding(.leading, w - 34)
        }
        .padding(.trailing, 30)
        .task { tint = await Accent.of(item) }
    }
}

/// Collections, Cascade (spec §3.8): the collection's own art in front, two of its films stepping back behind it;
/// on focus they spread.
private struct CascadeCard: View {
    let collection: HomeCollection
    @Environment(\.cardFocused) private var focused
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .leading) {
                ForEach(Array(collection.films.prefix(2).enumerated().reversed()), id: \.offset) { i, f in
                    Art(url: tmdbURL(f.posterPath, "w342"))
                        .frame(width: 200, height: 300).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .brightness(i == 0 ? (focused ? -0.3 : -0.45) : (focused ? -0.55 : -0.68))
                        .scaleEffect(i == 0 ? 0.93 : 0.86, anchor: .leading)
                        .offset(x: i == 0 ? (focused ? 62 : 44) : (focused ? 118 : 84))
                }
                Art(url: tmdbURL(collection.poster ?? collection.films.first?.posterPath, "w342"))
                    .frame(width: 200, height: 300).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(focused ? 0.55 : 0), radius: 16, y: 10)
            }
            .frame(width: 300, height: 330, alignment: .leading)
            .scaleEffect(focused ? 1.09 : 1, anchor: .leading)
            .animation(.spring(response: 0.45, dampingFraction: 0.72), value: focused)
            Text(collection.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(focused ? V1.ink : V1.ink2).lineLimit(1)
                .frame(width: 300, alignment: .leading)
        }
    }
}

/// The hold menu (spec §4.4): a small glass menu above the card, grown from .6 on a spring. Details opens the
/// title page (a show's page for an episode), Trailer when one exists, Hide removes the title from every row.
private struct HoldMenu: View {
    let item: MediaItem
    let entry: ContinueEntry?
    var focus: FocusState<String?>.Binding
    let close: () -> Void
    @EnvironmentObject private var router: TVRouter
    @State private var hasTrailer = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Details", "info.circle", "menu-details") { close(); router.openDetail = item }
            if hasTrailer { row("Trailer", "play.rectangle", "menu-trailer") { close(); router.trailer = item } }
            row("Hide", "eye.slash", "menu-hide") {
                close()
                withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { HiddenTitles.shared.hide(item) }
            }
        }
        .padding(12)
        .frame(width: 340)
        .modifier(MenuGlass())
        .task {
            focus.wrappedValue = "menu-details"
            hasTrailer = await TrailerService.key(for: item) != nil
        }
    }

    private func row(_ title: String, _ icon: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 24, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).frame(height: 58)
        }
        .buttonStyle(MenuRow())
        .focused(focus, equals: id)
    }
}

private struct MenuGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(tvOS 26.0, *) { content.glassEffect(.regular.tint(V1.page.opacity(0.4)), in: .rect(cornerRadius: 24)) }
        else { content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24)) }
    }
}

private struct MenuRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .foregroundStyle(V1.ink.opacity(focused ? 1 : 0.7))
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(focused ? 0.14 : 0)))
                .scaleEffect(focused ? 1.03 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: focused)
        }
    }
}

/// The system context menu (Adam, 2026-12-14: hold on a card gives Apple's own menu, not a drawn one).
struct TitleMenu: View {
    let item: MediaItem
    var entry: ContinueEntry? = nil
    @EnvironmentObject private var router: TVRouter
    @ObservedObject private var discover = TraktDiscover.shared

    var body: some View {
        if let e = entry {
            Button { router.play(PlayRequest(item: item, season: e.season, episode: e.episode), from: nil) } label: {
                Label(e.isEpisode ? "Resume \(e.episodeLine ?? "")" : "Resume", systemImage: "play.fill")
            }
        } else {
            Button { router.play(PlayRequest(item: item, season: item.isShow ? 1 : nil, episode: item.isShow ? 1 : nil), from: nil) } label: {
                Label("Play", systemImage: "play.fill")
            }
        }
        Button { router.openDetail = item } label: { Label("Details", systemImage: "info.circle") }
        Button { router.trailer = item } label: { Label("Trailer", systemImage: "film") }
        if !item.isShow {
            let seen = TraktService.shared.watchedMovieIDs.contains(item.id)
            Button { Task { await TraktDiscover.shared.toggleWatched(item) } } label: {
                Label(seen ? "Mark as Unwatched" : "Mark as Watched", systemImage: seen ? "eye.slash" : "checkmark.circle")
            }
        }
        let listed = discover.inWatchlist(item)
        Button { Task { await TraktDiscover.shared.toggleWatchlist(item) } } label: {
            Label(listed ? "Remove from Watchlist" : "Add to Watchlist", systemImage: listed ? "minus.circle" : "plus.circle")
        }
        Button(role: .destructive) { withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { HiddenTitles.shared.hide(item) } } label: {
            Label("Hide", systemImage: "eye.slash")
        }
    }
}

/// A numeral's outline, from the font's own glyph paths (SwiftUI text has no stroke). The glyphs' contours overlap
/// inside (a mark showed in the 2), so the path is merged into one shape first.
struct NumeralOutline: Shape {
    let text: String
    let size: CGFloat
    /// The merged outline, y-down, its left at 0 and its foot at 0.
    static func outline(_ text: String, _ size: CGFloat) -> CGPath {
        let font = UIFont.systemFont(ofSize: size, weight: .black) as CTFont
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let cg = CGMutablePath()
        for run in (CTLineGetGlyphRuns(l) as! [CTRun]) {
            let f = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] as! CTFont
            let n = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: n), pos = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: n), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: n), &pos)
            for i in 0..<n { if let g = CTFontCreatePathForGlyph(f, glyphs[i], nil) { cg.addPath(g, transform: CGAffineTransform(translationX: pos[i].x, y: 0)) } }
        }
        let merged = cg.normalized()
        let b = merged.boundingBoxOfPath
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -b.minX, ty: b.maxY)
        return merged.copy(using: &flip) ?? merged
    }
    /// The drawn width, with room for the stroke.
    static func width(_ text: String, size: CGFloat) -> CGFloat { outline(text, size).boundingBoxOfPath.width + 6 }
    static func height(_ text: String, size: CGFloat) -> CGFloat { outline(text, size).boundingBoxOfPath.height + 6 }
    func path(in rect: CGRect) -> Path {
        let o = Self.outline(text, size)
        return Path(o).offsetBy(dx: rect.minX + 3, dy: rect.maxY - o.boundingBoxOfPath.height - 3)
    }
}


/// Focus and scroll state for Home, watched only by the parts that show it.
@MainActor
final class HomeFocus: ObservableObject {
    @Published var row: String?
    @Published var heroID: String?
    @Published var depth: Double = 0
    /// The field's art: set once focus rests a moment, not on every card passed while flying through (each change
    /// made the field fetch and crossfade a new palette).
    @Published private(set) var art: MediaItem?
    private var artTask: Task<Void, Never>?
    func focusArt(_ item: MediaItem) {
        artTask?.cancel()
        artTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, self?.art?.key != item.key else { return }
            self?.art = item
            // Form: the logo's dots made while focus rests here, so the title opens out of the card at once
            FormLogo.prefetch(item)
            // and the page's backdrop, decoded before Enter so the page's first frame never waits on it
            if let u = tmdbURL(item.backdropPath ?? item.posterPath, "original") { ArtMemo.warm([u]) }
        }
    }
    func hero(_ entries: [ContinueEntry]) -> ContinueEntry? { entries.first { $0.id == heroID } ?? entries.first }
}

private struct RowTitle: View {
    let text: String
    @ObservedObject var hf: HomeFocus
    let rid: String
    var body: some View {
        Text(text).font(.system(size: 28, weight: .bold)).foregroundStyle(hf.row == rid ? V1.ink : V1.ink2)
            .animation(.easeOut(duration: 0.25), value: hf.row == rid)
    }
}

private struct HeroBackdropLayer: View {
    @ObservedObject var hf: HomeFocus
    let entries: [ContinueEntry]
    let stage: FieldStage
    var body: some View {
        let e = hf.hero(entries)
        ZStack { if let e { HeroBackdrop(item: e.item) } }
            .opacity(1 - hf.depth)
            .animation(.smooth(duration: 0.3), value: hf.depth)
            // the people in the hero's art keep their dots off (R28)
            .task(id: e?.item.backdropPath) {
                stage.mask = await PersonMasks.mask(for: e?.item.backdropPath, box: CGRect(x: 360, y: 0, width: 1560, height: 880))
            }
            .onChange(of: hf.depth > 0.5) { _, away in if away { stage.mask = nil } }
    }
}

private struct HomeFieldLayer: View {
    @ObservedObject var hf: HomeFocus
    let entries: [ContinueEntry]
    let stage: FieldStage
    var body: some View {
        // spacing 34 on Home (about 2350 dots, not 3036): the rows scroll over it
        DotFieldView(stage: stage, art: (hf.art ?? hf.hero(entries)?.item).flatMap { $0.backdropPath ?? $0.posterPath },
                     spacing: 34, clearReach: 34, clearFloor: 0)
    }
}

private struct HeroBlockLayer: View {
    @ObservedObject var hf: HomeFocus
    let entries: [ContinueEntry]
    var focus: FocusState<String?>.Binding
    var body: some View {
        HeroBlock(entry: hf.hero(entries), focus: focus)
            .frame(height: 690, alignment: .topLeading)
            .opacity(1 - hf.depth)
            .offset(y: -80 * hf.depth)
            .blur(radius: 4 * hf.depth)
            .animation(.smooth(duration: 0.3), value: hf.depth)
    }
}


private struct RowOnScreenKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues { var rowOnScreen: Bool { get { self[RowOnScreenKey.self] } set { self[RowOnScreenKey.self] = newValue } } }


/// The server waking: a small glass pill, three dots running a slow wave.
private struct ServerWaking: View {
    var body: some View {
        HStack(spacing: 14) {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().fill(Theme.lamp).frame(width: 7, height: 7)
                            .opacity(0.35 + 0.65 * (0.5 + 0.5 * sin(t * 4 - Double(i) * 0.9)))
                    }
                }
            }
            Text("Waking server").font(.system(size: 21, weight: .semibold)).foregroundStyle(V1.ink2)
        }
        .padding(.horizontal, 20).frame(height: 48)
        .modifier(WakingGlass())
    }
}
private struct WakingGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(tvOS 26.0, *) { content.glassEffect(.regular.tint(.black.opacity(0.3)), in: .capsule) }
        else { content.background(.ultraThinMaterial, in: Capsule()) }
    }
}
