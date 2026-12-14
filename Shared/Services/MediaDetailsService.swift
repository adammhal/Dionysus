import Foundation

/// Extra TMDB data the redesign needs: runtime, genres, cast, logo, seasons.
struct MediaExtras: Sendable {
    struct Cast: Identifiable, Sendable { let id: Int; let name: String; let profilePath: String? }
    struct Season: Identifiable, Sendable { var id: Int { number }; let number: Int; let name: String; let episodeCount: Int; let posterPath: String? }
    var runtime: Int?
    var genres: [String] = []
    var cast: [Cast] = []
    var logoPath: String?
    var seasons: [Season] = []
}

actor MediaDetailsService {
    static let shared = MediaDetailsService()
    private var cache: [String: MediaExtras] = [:]
    private var logoCache: [String: String] = [:]

    private struct Raw: Decodable {
        struct G: Decodable { let name: String }
        struct C: Decodable { let id: Int; let name: String; let profile_path: String? }
        struct Credits: Decodable { let cast: [C] }
        struct L: Decodable { let file_path: String; let iso_639_1: String?; let vote_average: Double? }
        struct Images: Decodable { let logos: [L] }
        struct S: Decodable { let season_number: Int; let name: String; let episode_count: Int?; let poster_path: String? }
        let runtime: Int?
        let episode_run_time: [Int]?
        let genres: [G]?
        let credits: Credits?
        let images: Images?
        let seasons: [S]?
    }

    func extras(for item: MediaItem) async -> MediaExtras {
        if let hit = cache[item.key] { return hit }
        let kind = item.isShow ? "tv" : "movie"
        let key = SettingsManager.shared.tmdbApiKey
        guard let url = URL(string: "https://api.themoviedb.org/3/\(kind)/\(item.id)?api_key=\(key)&append_to_response=credits,images&include_image_language=en,null") else { return MediaExtras() }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let raw = try JSONDecoder().decode(Raw.self, from: data)
            let logo = raw.images?.logos.filter { $0.iso_639_1 == "en" }.max { ($0.vote_average ?? 0) < ($1.vote_average ?? 0) }?.file_path
            let e = MediaExtras(
                runtime: raw.runtime ?? raw.episode_run_time?.first,
                genres: raw.genres?.map(\.name) ?? [],
                cast: (raw.credits?.cast ?? []).prefix(14).map { .init(id: $0.id, name: $0.name, profilePath: $0.profile_path) },
                logoPath: logo,
                seasons: (raw.seasons ?? []).filter { $0.season_number > 0 }.map { .init(number: $0.season_number, name: $0.name, episodeCount: $0.episode_count ?? 0, posterPath: $0.poster_path) })
            cache[item.key] = e
            if let logo { logoCache[item.key] = logo }
            return e
        } catch { return MediaExtras() }
    }

    /// Logo only, for heroes and cards. Uses the extras call so it is fetched once.
    func logo(for item: MediaItem) async -> String? {
        if let l = logoCache[item.key] { return l }
        return await extras(for: item).logoPath
    }
}

/// Trakt discovery: recommendations, watchlist and up next, so the app replaces opening Trakt.
@MainActor
final class TraktDiscover: ObservableObject {
    static let shared = TraktDiscover()
    struct UpNext: Identifiable { var id: String { "\(show.id)-\(season)-\(number)" }; let show: MediaItem; let season: Int; let number: Int; let title: String?; let completed: Int; let aired: Int }
    @Published var recommended: [MediaItem] = []
    @Published var watchlist: [MediaItem] = []
    @Published var upNext: [UpNext] = []

    private struct IDs: Decodable { let trakt: Int?; let tmdb: Int? }
    private struct Obj: Decodable { let ids: IDs }
    private struct ListRow: Decodable { let movie: Obj?; let show: Obj? }
    private struct Watched: Decodable { let show: Obj; let last_watched_at: String? }
    private struct Progress: Decodable {
        struct Ep: Decodable { let season: Int; let number: Int; let title: String? }
        let aired: Int; let completed: Int; let next_episode: Ep?
    }

    private func get<T: Decodable>(_ path: String, as: T.Type) async -> T? {
        guard let token = TraktService.shared.accessToken, let url = URL(string: "https://api.trakt.tv\(path)") else { return nil }
        var r = URLRequest(url: url)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("2", forHTTPHeaderField: "trakt-api-version")
        r.setValue(Secrets.traktClientID, forHTTPHeaderField: "trakt-api-key")
        guard let (data, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func resolve(movie: Int?) async -> MediaItem? {
        guard let id = movie, let m = try? await APIService.shared.fetchMovie(id: id) else { return nil }
        return .movie(m)
    }
    private func resolve(show: Int?) async -> MediaItem? {
        guard let id = show, let s = try? await APIService.shared.fetchTVShow(id: id) else { return nil }
        return .tvShow(s)
    }

    // MARK: Write back to Trakt, so the app is the only place you need.
    private func post(_ path: String, _ body: [String: Any]) async -> Bool {
        guard let token = TraktService.shared.accessToken, let url = URL(string: "https://api.trakt.tv\(path)") else { return false }
        var r = URLRequest(url: url); r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("2", forHTTPHeaderField: "trakt-api-version")
        r.setValue(Secrets.traktClientID, forHTTPHeaderField: "trakt-api-key")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (_, resp) = try? await URLSession.shared.data(for: r), let code = (resp as? HTTPURLResponse)?.statusCode else { return false }
        return (200..<300).contains(code)
    }
    private func payload(_ item: MediaItem) -> [String: Any] { [item.isShow ? "shows" : "movies": [["ids": ["tmdb": item.id]]]] }

    func inWatchlist(_ item: MediaItem) -> Bool { watchlist.contains { $0.key == item.key } }

    /// Adds or removes the title on your Trakt watchlist. The change shows at once and rolls back if Trakt refuses.
    @discardableResult func toggleWatchlist(_ item: MediaItem) async -> Bool {
        let on = inWatchlist(item)
        if on { watchlist.removeAll { $0.key == item.key } } else { watchlist.insert(item, at: 0) }
        let ok = await post(on ? "/sync/watchlist/remove" : "/sync/watchlist", payload(item))
        if !ok { if on { watchlist.insert(item, at: 0) } else { watchlist.removeAll { $0.key == item.key } } }
        return ok
    }

    /// Trakt favourites (v1.9 icon key). Read once, then kept here.
    private var favourites: Set<String>?
    func isFavourite(_ item: MediaItem) async -> Bool {
        if favourites == nil {
            async let m = get("/sync/favorites/movies", as: [ListRow].self)
            async let sh = get("/sync/favorites/shows", as: [ListRow].self)
            let (a, b) = await (m, sh)
            var f = Set<String>()
            for r in a ?? [] { if let id = r.movie?.ids.tmdb { f.insert("mv-\(id)") } }
            for r in b ?? [] { if let id = r.show?.ids.tmdb { f.insert("tv-\(id)") } }
            favourites = f
        }
        return favourites?.contains(item.key) ?? false
    }
    @discardableResult func setFavourite(_ item: MediaItem, on: Bool) async -> Bool {
        if on { favourites?.insert(item.key) } else { favourites?.remove(item.key) }
        let ok = await post(on ? "/sync/favorites" : "/sync/favorites/remove", payload(item))
        if !ok { if on { favourites?.remove(item.key) } else { favourites?.insert(item.key) } }
        return ok
    }

    /// Your Trakt ratings (1 to 10), read once.
    private var myRatings: [String: Int]?
    private struct Rated: Decodable { let rating: Int; let movie: Obj?; let show: Obj? }
    func myRating(_ item: MediaItem) async -> Int? {
        if myRatings == nil {
            async let m = get("/sync/ratings/movies", as: [Rated].self)
            async let sh = get("/sync/ratings/shows", as: [Rated].self)
            let (a, b) = await (m, sh)
            var r: [String: Int] = [:]
            for x in a ?? [] { if let id = x.movie?.ids.tmdb { r["mv-\(id)"] = x.rating } }
            for x in b ?? [] { if let id = x.show?.ids.tmdb { r["tv-\(id)"] = x.rating } }
            myRatings = r
        }
        return myRatings?[item.key]
    }

    /// Marks a movie watched or unwatched in your Trakt history.
    @discardableResult func toggleWatched(_ item: MediaItem) async -> Bool {
        let t = TraktService.shared, on = t.watchedMovieIDs.contains(item.id)
        if on { t.watchedMovieIDs.remove(item.id) } else { t.watchedMovieIDs.insert(item.id) }
        let ok = await post(on ? "/sync/history/remove" : "/sync/history", payload(item))
        if !ok { if on { t.watchedMovieIDs.insert(item.id) } else { t.watchedMovieIDs.remove(item.id) } }
        return ok
    }

    /// Marks one episode watched or unwatched.
    @discardableResult func setEpisode(_ show: MediaItem, season: Int, episode: Int, watched: Bool) async -> Bool {
        let t = TraktService.shared, key = "\(show.id)-\(season)-\(episode)"
        if watched { t.watchedEpisodeIDs.insert(key) } else { t.watchedEpisodeIDs.remove(key) }
        let body: [String: Any] = ["shows": [["ids": ["tmdb": show.id], "seasons": [["number": season, "episodes": [["number": episode]]]]]]]
        let ok = await post(watched ? "/sync/history" : "/sync/history/remove", body)
        if !ok { if watched { t.watchedEpisodeIDs.remove(key) } else { t.watchedEpisodeIDs.insert(key) } }
        return ok
    }

    func refresh() async {
        guard TraktService.shared.isAuthenticated else { return }
        async let recM = get("/recommendations/movies?limit=12&ignore_collected=true", as: [Obj].self)
        async let recS = get("/recommendations/shows?limit=8&ignore_collected=true", as: [Obj].self)
        async let wl = get("/sync/watchlist?sort_by=added&sort_how=desc", as: [ListRow].self)
        async let watched = get("/sync/watched/shows?extended=noseasons", as: [Watched].self)
        let (rm, rs, w, ws) = await (recM, recS, wl, watched)

        // every title resolved at once, kept in order (one at a time it was most of Home's wait)
        enum Ask: Sendable { case movie(Int?), show(Int?) }
        func resolveAll(_ asks: [Ask]) async -> [MediaItem] {
            let found = await withTaskGroup(of: (Int, MediaItem?).self) { g in
                for (i, a) in asks.enumerated() {
                    g.addTask {
                        switch a {
                        case .movie(let id): return (i, await self.resolve(movie: id))
                        case .show(let id): return (i, await self.resolve(show: id))
                        }
                    }
                }
                var r: [Int: MediaItem] = [:]
                for await (i, m) in g { if let m { r[i] = m } }
                return r
            }
            return asks.indices.compactMap { found[$0] }
        }
        async let recsA = resolveAll((rm ?? []).prefix(12).map { .movie($0.ids.tmdb) } + (rs ?? []).prefix(8).map { .show($0.ids.tmdb) })
        async let listA = resolveAll((w ?? []).prefix(16).compactMap { r in r.movie.map { .movie($0.ids.tmdb) } ?? r.show.map { .show($0.ids.tmdb) } })
        let recent = Array((ws ?? []).sorted { ($0.last_watched_at ?? "") > ($1.last_watched_at ?? "") }.prefix(8))
        async let nextA = withTaskGroup(of: (Int, UpNext?).self) { g in
            for (i, row) in recent.enumerated() {
                g.addTask {
                    guard let trakt = row.show.ids.trakt, let p = await self.get("/shows/\(trakt)/progress/watched", as: Progress.self), let ep = p.next_episode,
                          let show = await self.resolve(show: row.show.ids.tmdb) else { return (i, nil) }
                    return (i, UpNext(show: show, season: ep.season, number: ep.number, title: ep.title, completed: p.completed, aired: p.aired))
                }
            }
            var r: [Int: UpNext] = [:]
            for await (i, u) in g { if let u { r[i] = u } }
            return recent.indices.compactMap { r[$0] }
        }
        let (recs, list, next) = await (recsA, listA, nextA)
        recommended = recs
        watchlist = list
        upNext = next
    }
}
