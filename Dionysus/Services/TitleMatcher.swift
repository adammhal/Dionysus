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

    func match(_ filename: String) async -> MediaItem? {
        if let hit = cache[filename] { return hit }
        let p = Self.parse(filename)
        guard !p.title.isEmpty, let results = try? await APIService.shared.searchAll(query: p.title) else { cache[filename] = .some(nil); return nil }
        let pool = results.filter { $0.isShow == p.isShow }
        let best = pool.first { p.year == nil || $0.year == p.year } ?? pool.first ?? results.first
        cache[filename] = best
        return best
    }
}
