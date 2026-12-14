import Foundation

/// Whether a title can be played at all (design language v1.6 items 1 and 16). Real sources win: if any source
/// that is not a theatre copy exists, it is out, whatever the dates say. Only with no real source do the dates
/// decide between "coming" (a future digital, disc or premiere date, shown in lamp gold) and "in theatres".
/// Theatre copies never count (APIService.searchTorrents already drops them).
@MainActor
enum ReleaseStatus {
    enum State: Equatable { case unknown, playable, coming(Date?), theatres }
    private static var cache: [String: (State, Date)] = [:]

    static func of(_ item: MediaItem, season: Int? = nil, episode: Int? = nil, airDate: String? = nil) async -> State {
        let key = "\(item.key)-\(season ?? 0)-\(episode ?? 0)"
        if let (s, at) = cache[key], Date().timeIntervalSince(at) < 1800 { return s }
        let s = await compute(item, season: season, episode: episode, airDate: airDate)
        cache[key] = (s, Date())
        return s
    }

    private static func compute(_ item: MediaItem, season: Int?, episode: Int?, airDate: String?) async -> State {
        // an episode that has not aired yet is coming, whatever a search turns up
        if item.isShow, let d = day(airDate), d > Date() { return .coming(d) }
        // before its premiere a film is coming, whatever the sites list (unreleased films draw fakes)
        let dates = item.isShow ? (digital: nil, theatrical: nil) : await movieDates(item.id)
        if !item.isShow, let first = [dates.theatrical, dates.digital].compactMap({ $0 }).min(), first > Date() { return .coming(first) }
        if await hasRealSource(item, season: season, episode: episode) { return .playable }
        if item.isShow {
            // aired, but nothing found yet: still offer Play; the player will say if it really has nothing
            return airDate == nil ? .unknown : .playable
        }
        if let digital = dates.digital {
            return digital > Date() ? .coming(digital) : .unknown
        }
        if let theatrical = dates.theatrical, theatrical <= Date() { return .theatres }
        return .coming(dates.theatrical ?? day(item.underlyingMedia.releaseDate))
    }

    private static func hasRealSource(_ item: MediaItem, season: Int?, episode: Int?) async -> Bool {
        var q = item.title
        if let s = season, let e = episode { q += String(format: " S%02dE%02d", s, e) } else if !item.isShow { q += " \(item.year)" }
        let imdb = await APIService.shared.fetchImdbId(for: item.underlyingMedia)
        let found = (try? await APIService.shared.searchTorrents(query: q, imdbId: imdb, tmdbId: imdb == nil ? item.id : nil)) ?? []
        return !found.isEmpty
    }

    /// TMDB release dates, any region: the earliest digital (4) or physical (5) date, and the earliest theatrical (2, 3).
    private static func movieDates(_ id: Int) async -> (digital: Date?, theatrical: Date?) {
        struct R: Decodable { struct C: Decodable { struct D: Decodable { let release_date: String; let type: Int }; let release_dates: [D] }; let results: [C] }
        let api = await SettingsManager.shared.tmdbApiKey
        guard let url = URL(string: "https://api.themoviedb.org/3/movie/\(id)/release_dates?api_key=\(api)"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let r = try? JSONDecoder().decode(R.self, from: data) else { return (nil, nil) }
        let all = r.results.flatMap(\.release_dates)
        func earliest(_ types: Set<Int>) -> Date? { all.filter { types.contains($0.type) }.compactMap { day(String($0.release_date.prefix(10))) }.min() }
        return (earliest([4, 5]), earliest([2, 3]))
    }

    /// One formatter for every call (a new one per call is slow, and this is called from views).
    private static let dayFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .current; return f }()
    static func day(_ s: String?) -> Date? {
        guard let s, s.count >= 10 else { return nil }
        return dayFormat.date(from: String(s.prefix(10)))
    }
}
