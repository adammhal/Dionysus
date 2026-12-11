import Foundation

/// Smart Get: the server (Claude Haiku) picks the source Adam would choose and says why in one line.
struct SmartPick: Decodable, Equatable {
    let pickId: String?
    let backupId: String?
    let confidence: String
    let reason: String
    let by: String?
    var sure: Bool { confidence == "high" }
}

enum SmartPicker {
    private static let url = URL(string: "https://dionysus-server-py-production.up.railway.app/api/v1/assist/pick")!

    /// Sends what was asked for and the candidates; ids are the torrents' own ids.
    static func pick(item: MediaItem, season: Int?, episode: Int?, wholeSeries: Bool, episodeCount: Int? = nil, said: String? = nil, from torrents: [Torrent]) async -> SmartPick? {
        let sources: [[String: Any]] = torrents.prefix(60).map { t in
            var d: [String: Any] = ["id": t.id, "name": t.name]
            if let s = t.size { d["size"] = s }
            if let q = t.quality { d["quality"] = q }
            if let s = t.seeders, let n = Int(s) { d["seeders"] = n }
            if let c = t.rdCached { d["cached"] = c }
            return d
        }
        var body: [String: Any] = ["tmdb_id": item.id, "media_type": item.isShow ? "tv" : "movie", "title": item.title, "whole_series": wholeSeries, "sources": sources]
        if !item.year.isEmpty { body["year"] = item.year }
        if let season { body["season"] = season }
        if let episode { body["episode"] = episode }
        if let episodeCount { body["episode_count"] = episodeCount }
        if let said { body["said"] = said }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        return try? dec.decode(SmartPick.self, from: data)
    }
}

extension SmartPicker {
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
        var req = URLRequest(url: URL(string: "https://dionysus-server-py-production.up.railway.app/api/v1/assist/blocked")!, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["magnet": magnet, "name": t.name])
        Task { _ = try? await URLSession.shared.data(for: req) }
    }
}

enum ReleaseName {
    /// "JoJos.Bizarre.Adventure.S06E03.1080p" reads as "JoJos Bizarre Adventure S06E03 1080p".
    static func readable(_ name: String) -> String {
        name.replacingOccurrences(of: "[._]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}
