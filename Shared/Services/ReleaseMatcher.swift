import Foundation

/// Reads the season and episode tags in a release name, so a search for S06E02 shows only S06E02.
enum ReleaseMatcher {
    struct Tags {
        var episodes: [(season: Int, episode: Int)] = []
        var seasons: Set<Int> = []
        var complete = false
        var isPack: Bool { episodes.isEmpty && (!seasons.isEmpty || complete) }
    }

    static func tags(_ name: String) -> Tags {
        let n = name.uppercased().replacingOccurrences(of: "[._]", with: " ", options: .regularExpression)
        var t = Tags()
        // S06E02, S06E02E03, S06E02-E04, S06 E02
        for m in n.matches(of: #/S(\d{1,2}) ?E(\d{1,3})(?:-?E?(\d{1,3}))?/#) {
            guard let s = Int(m.1), let e = Int(m.2) else { continue }
            let last = m.3.flatMap { Int($0) } ?? e
            for x in e...max(e, last) { t.episodes.append((s, x)) }
        }
        // 6x02
        for m in n.matches(of: #/\b(\d{1,2})X(\d{2,3})\b/#) {
            if let s = Int(m.1), let e = Int(m.2) { t.episodes.append((s, e)) }
        }
        // SEASON 6 EPISODE 2
        for m in n.matches(of: #/SEASON ?(\d{1,2}) ?EPISODE ?(\d{1,3})/#) {
            if let s = Int(m.1), let e = Int(m.2) { t.episodes.append((s, e)) }
        }
        // Ranges: S01-S06, S01-06, SEASON 1-6, SEASONS 1 TO 6
        for m in n.matches(of: #/(?:S|SEASONS? ?)(\d{1,2}) ?(?:-|TO|~) ?S?(\d{1,2})\b/#) {
            if let a = Int(m.1), let b = Int(m.2), a <= b, b - a < 40 { t.seasons.formUnion(a...b) }
        }
        // Single seasons: S06 (not followed by E), SEASON 6
        for m in n.matches(of: #/\bS(\d{1,2})\b(?! ?E\d)/#) { if let s = Int(m.1) { t.seasons.insert(s) } }
        for m in n.matches(of: #/SEASON ?(\d{1,2})\b(?! ?EPISODE)/#) { if let s = Int(m.1) { t.seasons.insert(s) } }
        t.complete = n.contains("COMPLETE") || n.contains("COLLECTION") || n.contains("ALL SEASONS")
        return t
    }

    /// The season and episode a free-text query asks for: "jojo s06e02", "the bear S03".
    static func target(in query: String) -> (season: Int, episode: Int?)? {
        let q = query.uppercased()
        if let m = q.firstMatch(of: #/S(\d{1,2}) ?E(\d{1,3})/#), let s = Int(m.1), let e = Int(m.2) { return (s, e) }
        if let m = q.firstMatch(of: #/\b(\d{1,2})X(\d{2,3})\b/#), let s = Int(m.1), let e = Int(m.2) { return (s, e) }
        if let m = q.firstMatch(of: #/\bS(\d{1,2})\b/#), let s = Int(m.1) { return (s, nil) }
        if let m = q.firstMatch(of: #/SEASON ?(\d{1,2})/#), let s = Int(m.1) { return (s, nil) }
        return nil
    }

    /// Filters sources to a season or an episode.
    /// Episode: exact episode releases. If there are none, season packs that contain it.
    /// Season: packs for that season. If there are none, that season's episodes.
    /// Nothing matched at all: everything, so the list is never empty because of the filter.
    static func filter(_ torrents: [Torrent], season: Int?, episode: Int?) -> [Torrent] {
        guard let season else { return torrents }
        let tagged = torrents.map { ($0, tags($0.name)) }
        func packHas(_ t: Tags) -> Bool { t.isPack && (t.seasons.contains(season) || (t.complete && t.seasons.isEmpty)) }
        var out: [Torrent]
        if let episode {
            out = tagged.filter { $0.1.episodes.contains { $0.season == season && $0.episode == episode } }.map(\.0)
            if out.isEmpty { out = tagged.filter { packHas($0.1) }.map(\.0) }
        } else {
            out = tagged.filter { packHas($0.1) }.map(\.0)
            if out.isEmpty { out = tagged.filter { $0.1.episodes.contains { $0.season == season } }.map(\.0) }
        }
        return out.isEmpty ? torrents : out
    }
}
