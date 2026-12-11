import Foundation

/// Turns a release name ("Fight.Club.1999.2160p...") into its TMDB title, so files get their poster.
actor TitleMatcher {
    static let shared = TitleMatcher()
    private var cache: [String: MediaItem?] = [:]

    static func parse(_ name: String) -> (title: String, year: String?, isShow: Bool) {
        let clean = name.replacingOccurrences(of: "[._]", with: " ", options: .regularExpression)
        let ns = clean as NSString
        let show = clean.range(of: #"\b[Ss]\d{1,2}([Ee]\d{1,3})?\b|\bSeason\b|\bComplete\b"#, options: .regularExpression)
        let year = clean.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression)
        let quality = clean.range(of: #"\b(2160p|1080p|720p|480p|4K|WEB|BluRay|HDTV|REMUX)\b"#, options: [.regularExpression, .caseInsensitive])
        let cut = [show?.lowerBound, year?.lowerBound, quality?.lowerBound].compactMap { $0 }.min() ?? clean.endIndex
        var title = String(clean[..<cut]).replacingOccurrences(of: #"[\[\(].*?[\]\)]"#, with: "", options: .regularExpression)
        title = title.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-")))
        _ = ns
        return (title, year.map { String(clean[$0]) }, show != nil)
    }

    /// The season a release name says ("S06E02", "Season 6"), to tell apart shows that share a name.
    static func season(in name: String) -> Int? {
        let n = name.replacingOccurrences(of: "[._]", with: " ", options: .regularExpression).uppercased()
        if let m = n.firstMatch(of: #/\bS(\d{1,2})(?:E\d{1,3})?\b/#) { return Int(m.1) }
        if let m = n.firstMatch(of: #/SEASON ?(\d{1,2})/#) { return Int(m.1) }
        return nil
    }

    /// The title for one torrent. A match Adam set for this torrent wins; nothing else shares it.
    func match(_ filename: String, hash: String?) async -> MediaItem? {
        if let hash, let fixed = await MatchOverrides.shared.item(for: hash) { return fixed }
        return await match(filename)
    }

    func match(_ filename: String) async -> MediaItem? {
        if let hit = cache[filename] { return hit }
        let p = Self.parse(filename)
        guard !p.title.isEmpty, let results = try? await APIService.shared.searchAll(query: p.title) else { cache[filename] = .some(nil); return nil }
        let pool = results.filter { $0.isShow == p.isShow }
        var best = pool.first { p.year == nil || $0.year == p.year } ?? pool.first ?? results.first
        // "[Judas] JoJo - S06E02": only a show that has a season 6 can be it
        if p.isShow, let season = Self.season(in: filename) {
            for candidate in pool.prefix(4) {
                if let d = try? await APIService.shared.fetchTVShowDetails(id: candidate.id), d.numberOfSeasons >= season {
                    best = candidate; break
                }
            }
        }
        cache[filename] = best
        return best
    }
}

/// Titles Adam set by hand, one per torrent (by its hash), kept on the device.
@MainActor @Observable
final class MatchOverrides {
    static let shared = MatchOverrides()
    /// Bumps on every change, so screens showing a torrent look it up again.
    private(set) var version = 0
    private var items: [String: Stored] = [:]
    private let key = "library.matchOverrides"

    private struct Stored: Codable {
        let movie: Movie?
        let show: TVShow?
        var item: MediaItem? { movie.map(MediaItem.movie) ?? show.map(MediaItem.tvShow) }
    }

    init() {
        if let d = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode([String: Stored].self, from: d) { items = saved }
    }

    func item(for hash: String) -> MediaItem? { items[hash.lowercased()]?.item }
    func isSet(_ hash: String) -> Bool { items[hash.lowercased()] != nil }

    func set(_ item: MediaItem?, for hash: String) {
        switch item {
        case .movie(let m)?: items[hash.lowercased()] = Stored(movie: m, show: nil)
        case .tvShow(let t)?: items[hash.lowercased()] = Stored(movie: nil, show: t)
        case nil: items[hash.lowercased()] = nil
        }
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: key) }
        version += 1
    }
}
