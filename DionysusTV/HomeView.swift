import SwiftUI

/// One Continue Watching entry: a title, and where to pick it up.
struct ContinueEntry: Identifiable {
    let id: String
    let item: MediaItem
    let season: Int?
    let episode: Int?
    let progress: Double
    let minutesLeft: Int?
    var isEpisode: Bool { season != nil && episode != nil }
    var episodeLine: String? {
        guard let s = season, let e = episode else { return nil }
        return "S\(s) · E\(e)"
    }
}

struct HomeRow: Identifiable {
    enum Shape { case portrait, landscape, top10, collection }
    let id: String
    let title: String
    let shape: Shape
    let items: [MediaItem]
}

/// Decoded from GET /api/v1/sync/continue. The server list is empty today, so Trakt is the fallback.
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
    @Published var continueItems: [ContinueEntry] = []
    @Published var rows: [HomeRow] = []
    @Published var error: Error?
    @Published var loaded = false

    private static let syncURL = URL(string: "https://dionysus-server-py-production.up.railway.app/api/v1/sync/continue?limit=20")!

    /// Fixed franchise names for collection rows. Each resolves to the first TMDB collection hit.
    private static let collectionNames = ["Star Wars Collection", "The Dark Knight Collection", "Jurassic Park Collection"]

    /// Themed rows. Three are chosen per day, so the set rotates daily.
    private static let themes: [(String, String)] = [
        ("Late-Night Thrillers", "with_genres=53&sort_by=vote_average.desc&vote_count.gte=500"),
        ("Heists", "with_genres=80&sort_by=popularity.desc&vote_count.gte=300"),
        ("Under 100 Minutes", "with_runtime.lte=100&sort_by=popularity.desc&vote_count.gte=200"),
        ("Hidden Gems", "sort_by=vote_average.desc&vote_count.gte=300&vote_count.lte=2000"),
        ("Binge It in a Weekend", "with_genres=18&sort_by=popularity.desc&vote_count.gte=200"),
        ("'90s Classics", "primary_release_date.gte=1990-01-01&primary_release_date.lte=1999-12-31&vote_average.gte=7&sort_by=popularity.desc"),
    ]

    func load() async {
        let api = APIService.shared
        async let trendingMovies = try? api.fetchMovies(from: "/trending/movie/week")
        async let trendingShows = try? api.fetchTVShows(from: "/trending/tv/week")
        async let popularShows = try? api.fetchTVShows(from: "/tv/popular")
        let tm = await trendingMovies ?? []
        let ts = await trendingShows ?? []
        let ps = await popularShows ?? []

        var out: [HomeRow] = []
        out.append(HomeRow(id: "top10", title: "Top 10 today", shape: .top10, items: tm.prefix(10).map(MediaItem.movie)))
        out.append(HomeRow(id: "tm", title: "Trending movies", shape: .portrait, items: tm.map(MediaItem.movie)))
        out.append(HomeRow(id: "ts", title: "Trending shows", shape: .portrait, items: ts.map(MediaItem.tvShow)))

        // Collections: first hit per franchise name.
        for name in Self.collectionNames {
            guard let hit = try? await api.searchCollections(name).first,
                  let detail = try? await api.fetchCollection(id: hit.id) else { continue }
            out.append(HomeRow(id: "col-\(hit.id)", title: detail.name, shape: .collection, items: detail.parts.prefix(3).map(MediaItem.movie)))
        }

        // Themed rows, rotating daily.
        let day = Int(Date().timeIntervalSince1970 / 86_400)
        for offset in 0..<3 {
            let (title, query) = Self.themes[(day + offset * 2) % Self.themes.count]
            if let movies = try? await api.discoverMovies(query) {
                out.append(HomeRow(id: "theme-\(title)", title: title, shape: .portrait, items: movies.map(MediaItem.movie)))
            }
        }

        // Because You Watched, from Trakt movie history.
        let history = await TraktService.shared.fetchHistory("movies", limit: 30)
        var seenIDs = Set<Int>()
        let watchedMovieIDs = history.compactMap { $0.movie?.ids.tmdb }.filter { seenIDs.insert($0).inserted }
        if let seed = watchedMovieIDs.first, let seedTitle = history.first(where: { $0.movie?.ids.tmdb == seed })?.movie?.title,
           let recs = try? await api.recommendations(movieID: seed) {
            out.append(HomeRow(id: "because", title: "Because You Watched \(seedTitle)", shape: .portrait, items: recs.prefix(20).map(MediaItem.movie)))
        }

        // Watch Again: movies Adam has already watched, most recent first.
        var again: [MediaItem] = []
        for id in watchedMovieIDs.prefix(12) {
            if let m = try? await api.fetchMovie(id: id) { again.append(.movie(m)) }
        }
        if !again.isEmpty { out.append(HomeRow(id: "again", title: "Watch Again", shape: .portrait, items: again)) }

        rows = out
        continueItems = await loadContinue()
        error = nil
        loaded = true
    }

    /// Server first. If it is empty or fails, Trakt shows give the next episode after the last one watched.
    private func loadContinue() async -> [ContinueEntry] {
        var out: [ContinueEntry] = []
        let token = Secrets.syncToken
        if !token.isEmpty {
            var request = URLRequest(url: Self.syncURL)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let (data, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200,
               let decoded = try? JSONDecoder().decode(SyncContinueResponse.self, from: data) {
                for entry in decoded.items {
                    let item: MediaItem?
                    if entry.media_type == "tv" {
                        item = (try? await APIService.shared.fetchTVShow(id: entry.tmdb_id)).map(MediaItem.tvShow)
                    } else {
                        item = (try? await APIService.shared.fetchMovie(id: entry.tmdb_id)).map(MediaItem.movie)
                    }
                    guard let item else { continue }
                    let pos = entry.position_s ?? 0, dur = entry.duration_s ?? 0
                    out.append(ContinueEntry(id: item.key + "-\(entry.season ?? 0)-\(entry.episode ?? 0)", item: item,
                                             season: entry.season, episode: entry.episode,
                                             progress: dur > 0 ? min(1, pos / dur) : 0,
                                             minutesLeft: dur > pos ? Int((dur - pos) / 60) : nil))
                }
            }
        }
        if !out.isEmpty { return out }

        // Trakt fallback: the episode after the latest watched one, per show.
        let shows = await TraktService.shared.fetchHistory("shows", limit: 40)
        var seen = Set<Int>()
        for entry in shows {
            guard let show = entry.show, let tmdb = show.ids.tmdb, let ep = entry.episode, seen.insert(tmdb).inserted else { continue }
            guard let tv = try? await APIService.shared.fetchTVShow(id: tmdb) else { continue }
            out.append(ContinueEntry(id: "tv-\(tmdb)-\(ep.season)-\(ep.number + 1)", item: .tvShow(tv),
                                     season: ep.season, episode: ep.number + 1, progress: 0, minutesLeft: nil))
            if out.count >= 8 { break }
        }
        return out
    }
}

struct HomeView: View {
    enum Filter { case all, movies, shows }

    var filter: Filter = .all
    @StateObject private var model = HomeModel()
    @ObservedObject private var hidden = HiddenTitles.shared
    @EnvironmentObject private var router: TVRouter
    @State private var path = NavigationPath()
    @State private var depth: Double = 0
    @State private var scroll = ScrollPosition()

    private var hiddenKeys: Set<String> { hidden.keys }

    private func visible(_ item: MediaItem) -> Bool {
        if hiddenKeys.contains(item.key) { return false }
        switch filter {
        case .all: return true
        case .movies: return !item.isShow
        case .shows: return item.isShow
        }
    }

    private var continueItems: [ContinueEntry] { model.continueItems.filter { visible($0.item) } }
    private var rows: [HomeRow] {
        model.rows.compactMap { row in
            let items = row.items.filter(visible)
            return items.isEmpty ? nil : HomeRow(id: row.id, title: row.title, shape: row.shape, items: items)
        }
    }

    /// The hero is the next episode of the focused Continue Watching item, else the top title.
    private var heroEntry: ContinueEntry? { continueItems.first }
    private var heroItem: MediaItem? { heroEntry?.item ?? rows.first(where: { $0.shape == .top10 })?.items.first }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                HouseBackdrop(item: heroItem, dim: depth)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 46) {
                        if let item = heroItem { HomeHero(item: item, entry: heroEntry) }
                        if !continueItems.isEmpty {
                            ContinueRow(entries: continueItems)
                        }
                        if let error = model.error { ErrorBanner(error: error) }
                        ForEach(rows) { row in
                            HomeRowView(row: row)
                        }
                    }
                    .padding(.bottom, 90)
                }
                .scrollClipDisabled()
                .scrollPosition($scroll)
                .onScrollGeometryChange(for: Double.self) { min(1, max(0, ($0.contentOffset.y + $0.contentInsets.top) / 700)) } action: { _, v in depth = v }
            }
            .navigationDestination(for: MediaItem.self) { TitleView(item: $0) }
            .task {
                await model.load()
                #if DEBUG
                if let y = router.homeScrollY { scroll.scrollTo(y: y) }
                #endif
            }
            .onChange(of: router.openDetail) { _, newValue in
                guard let newValue else { return }
                path.append(newValue)
                router.openDetail = nil
            }
        }
    }
}

/// Title, episode line, two lines of overview, progress and the primary key. Fixed slots.
struct HomeHero: View {
    let item: MediaItem
    let entry: ContinueEntry?
    @EnvironmentObject private var router: TVRouter
    @State private var tint = Theme.lamp
    @State private var dot = Theme.lamp
    /// v1.6: no playable release means no Play.
    @State private var playable = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            TitleMark(item: item, maxWidth: 560, maxHeight: 180)
                .frame(width: 560, height: 180, alignment: .bottomLeading)
                .padding(.bottom, 26)
            if let line = entry?.episodeLine {
                HStack(spacing: 10) {
                    Circle().fill(dot).frame(width: 9, height: 9)
                    Text("\(line)  \(entry?.item.title ?? "")").font(.system(size: 26, weight: .semibold)).foregroundStyle(Theme.ink)
                }
            }
            Text(item.underlyingMedia.overview).font(.system(size: 22)).foregroundStyle(Theme.ink2)
                .lineLimit(2).frame(width: 760, alignment: .leading).padding(.top, 12)
            if let entry, entry.progress > 0 {
                HStack(spacing: 20) {
                    Capsule().fill(dot.opacity(0.45)).frame(width: 300, height: 6)
                        .overlay(alignment: .leading) { Capsule().fill(Accent.lit(dot)).frame(width: 300 * entry.progress, height: 6) }
                    if let m = entry.minutesLeft {
                        Text("\(m) min left").font(.system(size: 20)).foregroundStyle(Theme.ink3)
                    }
                }
                .padding(.top, 18)
            }
            HStack(spacing: 16) {
                Button {
                    if let entry, entry.isEpisode {
                        router.play = PlayRequest(item: entry.item, season: entry.season, episode: entry.episode)
                    } else if item.isShow {
                        router.openDetail = item
                    } else {
                        router.play = PlayRequest(item: item, season: nil, episode: nil)
                    }
                } label: {
                    Label(entry?.isEpisode == true || !item.isShow ? "Play" : "Episodes", systemImage: "play.fill")
                        .font(.system(size: 24, weight: .semibold)).keyInk().lineLimit(1).fixedSize()
                        .frame(width: 170, height: 60)
                }
                .v1Key(primary: true, tint: tint, corner: 30)
                .disabled(!playable).opacity(playable ? 1 : 0.38)
                Button { router.openDetail = item } label: {
                    Text("Details").font(.system(size: 24, weight: .semibold)).keyInk().frame(width: 140, height: 60)
                }
                .v1Key(primary: false, tint: tint, corner: 30)
            }
            .padding(.top, 30)
        }
        .frame(width: 760, height: 590, alignment: .bottomLeading)
        .padding(.leading, 120)
        .padding(.top, 170)
        .frame(height: 760, alignment: .topLeading)
        .id(item.key)
        .transition(.opacity)
        .animation(.spring(duration: 0.55, bounce: 0.2), value: item.key)
        .task(id: item.key) {
            tint = await Accent.of(item)
            dot = await Accent.ofArt(item)
            if entry?.isEpisode != true, !item.isShow {
                let r = await ReleaseStatus.of(item)
                if case .coming = r { playable = false } else { playable = r != .theatres }
            } else { playable = true }
        }
    }
}

/// Continue Watching: landscape cards, no time-left label (the hero keeps it).
struct ContinueRow: View {
    let entries: [ContinueEntry]
    @EnvironmentObject private var router: TVRouter

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ShelfTitle(text: "Continue Watching")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 30) {
                    ForEach(entries) { entry in
                        Button {
                            if entry.isEpisode {
                                router.play = PlayRequest(item: entry.item, season: entry.season, episode: entry.episode)
                            } else {
                                router.openDetail = entry.item
                            }
                        } label: {
                            LandscapeCard(item: entry.item, subtitle: entry.episodeLine, progress: entry.progress)
                        }
                        .buttonStyle(LitCardStyle(radius: 16, lift: 1.07))
                        .contextMenu { TitleMenu(item: entry.item) }
                    }
                }
                .padding(.horizontal, TV.margin).padding(.vertical, 30)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

struct LandscapeCard: View {
    let item: MediaItem
    let subtitle: String?
    @State private var dot = Theme.lamp
    let progress: Double

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Art(url: tmdbURL(item.underlyingMedia.backdropPath, "w780"))
                .frame(width: 400, height: 225)
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.system(size: 21, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(1)
                if let subtitle { Text(subtitle).font(.system(size: 17)).foregroundStyle(Theme.ink2) }
            }
            .padding(14)
            if progress > 0 {
                Capsule().fill(Accent.lit(dot)).frame(width: 400 * progress, height: 4)
                    .frame(width: 400, height: 225, alignment: .bottomLeading)
            }
        }
        .frame(width: 400, height: 225)
        .task(id: item.key) { if progress > 0 { dot = await Accent.ofArt(item) } }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// A row of titles. Top 10 gets rank numbers; collections get a cascade.
struct HomeRowView: View {
    let row: HomeRow
    @EnvironmentObject private var router: TVRouter

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ShelfTitle(text: row.title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: row.shape == .top10 ? 0 : 30) {
                    ForEach(Array(row.items.enumerated()), id: \.element.key) { index, item in
                        switch row.shape {
                        case .top10:
                            RankedPoster(rank: index + 1, item: item)
                                .onTapGesture { router.openDetail = item }
                                .contextMenu { TitleMenu(item: item) }
                        case .collection:
                            Button { router.openDetail = item } label: { CollectionStack(item: item, back: Array(row.items.dropFirst().prefix(2))) }
                                .buttonStyle(LitCardStyle(radius: 20, lift: 1.07))
                                .contextMenu { TitleMenu(item: item) }
                        default:
                            Button { router.openDetail = item } label: { PosterCard(item: item, width: 220).overlay(alignment: .bottom) { WatchMark(item: item, width: 220) } }
                                .buttonStyle(LitCardStyle(radius: 20, lift: 1.07))
                                .contextMenu { TitleMenu(item: item) }
                        }
                    }
                }
                .padding(.horizontal, TV.margin).padding(.vertical, 30)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

/// A solid rank numeral with an outline, the poster covering its right edge.
struct RankedPoster: View {
    let rank: Int
    let item: MediaItem

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                ForEach([(-3.0, 0.0), (3.0, 0.0), (0.0, -3.0), (0.0, 3.0)], id: \.0) { dx, dy in
                    Text("\(rank)").font(.system(size: 200, weight: .black)).foregroundStyle(Theme.ink3)
                        .offset(x: dx, y: dy)
                }
                Text("\(rank)").font(.system(size: 200, weight: .black)).foregroundStyle(Theme.page)
            }
            .frame(height: 330, alignment: .bottom)
            .padding(.trailing, 60)
            PosterCard(item: item, width: 220).overlay(alignment: .bottom) { WatchMark(item: item, width: 220) }
                .padding(.leading, 96)
        }
        .frame(width: 96 + 220 + 60 - 34, height: 330, alignment: .bottomLeading)
        .padding(.trailing, 30)
    }
}

/// Collection art in front with two dimmed films behind, cascaded.
struct CollectionStack: View {
    let item: MediaItem
    let back: [MediaItem]

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(Array(back.enumerated()), id: \.element.key) { i, b in
                Art(url: tmdbURL(b.underlyingMedia.posterPath, "w500"))
                    .frame(width: 220, height: 330).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .brightness(i == 0 ? -0.45 : -0.68)
                    .offset(x: CGFloat(44 * (i + 1)))
            }
            Art(url: tmdbURL(item.underlyingMedia.posterPath, "w500"))
                .frame(width: 220, height: 330).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .frame(width: 330, height: 330, alignment: .leading)
    }
}

/// The hold-Enter menu: Details, Trailer (only when one exists), Hide.
struct TitleMenu: View {
    let item: MediaItem
    @EnvironmentObject private var router: TVRouter
    @State private var hasTrailer = false

    var body: some View {
        Button { router.openDetail = item } label: { Label("Details", systemImage: "info.circle") }
        if hasTrailer {
            Button { router.trailer = item } label: { Label("Trailer", systemImage: "play.rectangle") }
        }
        Button(role: .destructive) { HiddenTitles.shared.hide(item) } label: { Label("Hide", systemImage: "eye.slash") }
        .task { hasTrailer = await TrailerService.key(for: item) != nil }
    }
}

