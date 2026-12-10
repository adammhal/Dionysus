import Foundation

/// Smart Get in one call: the server understands the words, searches and picks.
struct SmartGetResult {
    let item: MediaItem
    let season: Int?
    let episode: Int?
    let wholeSeries: Bool
    let needsSeason: Bool
    var episodeCount: Int? = nil
    var torrents: [Torrent] = []
    var pick: SmartPick?
}

enum SmartGet {
    private static let base = "https://dionysus-server-py-production.up.railway.app/api/v1/assist/"

    private struct Item: Decodable {
        let tmdbId: Int; let mediaType: String; let title: String; let year: String?
        let posterPath: String?; let backdropPath: String?; let overview: String?; let vote: Double?
        let season: Int?; let episode: Int?; let wholeSeries: Bool?
        let seasons: [SeasonInfo]?
    }
    private struct SeasonInfo: Decodable { let number: Int; let episodes: Int? }
    private struct Reply: Decodable { let item: Item?; let needsSeason: Bool?; let sources: [Torrent]?; let pick: SmartPick? }

    /// Real-Debrid refused it with a copyright claim.
    static func isBlocked(_ error: Error) -> Bool {
        switch error as? APIError {
        case .infringingFile: return true
        case .realDebridCode(let code, _): return code == 35
        default: return false
        }
    }

    /// Tells the server, so no search offers it again.
    static func reportBlocked(_ t: Torrent) {
        guard let magnet = t.magnet else { return }
        var req = URLRequest(url: URL(string: base + "blocked")!, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["magnet": magnet, "name": t.name])
        Task { _ = try? await URLSession.shared.data(for: req) }
    }

    /// Only the title, season and episode (fast, about 0.2 s): enough to show the poster.
    static func resolve(said: String, _ cmd: VoiceCommand) async -> SmartGetResult? { await call("resolve", said, cmd, timeout: 6) }
    /// The whole thing: title, sources and the pick.
    static func get(said: String, _ cmd: VoiceCommand) async -> SmartGetResult? { await call("get", said, cmd, timeout: 25) }

    private static func call(_ path: String, _ said: String, _ cmd: VoiceCommand, timeout: TimeInterval) async -> SmartGetResult? {
        var body: [String: Any] = ["said": said, "title": cmd.title, "whole_series": cmd.wholeSeries]
        if let s = cmd.season { body["season"] = s }
        if let e = cmd.episode { body["episode"] = e }
        var req = URLRequest(url: URL(string: base + path)!, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let rd = SettingsManager.shared.realDebridApiKey
        if !rd.isEmpty { req.setValue(rd, forHTTPHeaderField: "X-RD-Token") }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        guard let r = try? dec.decode(Reply.self, from: data), let i = r.item else { return nil }
        let media: MediaItem = i.mediaType == "tv"
            ? .tvShow(TVShow(id: i.tmdbId, name: i.title, overview: i.overview ?? "", posterPath: i.posterPath, backdropPath: i.backdropPath, voteAverage: i.vote ?? 0, firstAirDate: i.year))
            : .movie(Movie(id: i.tmdbId, title: i.title, overview: i.overview ?? "", posterPath: i.posterPath, backdropPath: i.backdropPath, voteAverage: i.vote ?? 0, releaseDate: i.year))
        return SmartGetResult(item: media, season: i.season, episode: i.episode, wholeSeries: i.wholeSeries ?? false,
                              needsSeason: r.needsSeason ?? false, episodeCount: i.seasons?.first { $0.number == i.season }?.episodes, torrents: r.sources ?? [], pick: r.pick)
    }
}
