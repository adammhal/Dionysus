import Foundation

/// Typed or spoken words to one title, and for a show the season and episode.
/// Arc names count: the server reads TMDB's season names, so "steel ball run" is JoJo season 6.
struct Resolved: Equatable {
    let item: MediaItem
    let season: Int?
    let episode: Int?
    let seasonName: String?
}

enum SmartResolve {
    private struct Item: Decodable {
        let tmdbId: Int; let mediaType: String; let title: String; let year: String?
        let posterPath: String?; let backdropPath: String?; let overview: String?; let vote: Double?
        let season: Int?; let episode: Int?; let seasonName: String?
    }
    private struct Reply: Decodable { let item: Item? }

    static func resolve(_ text: String) async -> Resolved? {
        let t = ReleaseMatcher.target(in: text)
        // the title without "S06E03", "season 2" and the like
        let title = text.replacingOccurrences(of: #"(?i)\bs\d{1,2}\s?e\d{1,3}\b|\b\d{1,2}x\d{2,3}\b|\bs\d{1,2}\b|\bseason ?\d{1,2}\b|\bepisode ?\d{1,3}\b"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        var episode = t?.episode
        if episode == nil, let m = text.lowercased().firstMatch(of: #/episode ?(\d{1,3})/#) { episode = Int(m.1) }
        var body: [String: Any] = ["said": text, "title": title.isEmpty ? text : title]
        if let s = t?.season { body["season"] = s }
        if let episode { body["episode"] = episode }
        var req = URLRequest(url: URL(string: "https://dionysus-server-py-production.up.railway.app/api/v1/assist/resolve")!, timeoutInterval: 6)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        guard let i = (try? dec.decode(Reply.self, from: data))?.item else { return nil }
        let media: MediaItem = i.mediaType == "tv"
            ? .tvShow(TVShow(id: i.tmdbId, name: i.title, overview: i.overview ?? "", posterPath: i.posterPath, backdropPath: i.backdropPath, voteAverage: i.vote ?? 0, firstAirDate: i.year))
            : .movie(Movie(id: i.tmdbId, title: i.title, overview: i.overview ?? "", posterPath: i.posterPath, backdropPath: i.backdropPath, voteAverage: i.vote ?? 0, releaseDate: i.year))
        return Resolved(item: media, season: i.season, episode: i.episode, seasonName: i.seasonName)
    }
}
