import Foundation

/// Just enough Real-Debrid for the lab: the library, a torrent's files, and a stream link for one of them.
enum RD {
    struct Torrent: Decodable, Identifiable, Hashable {
        let id: String
        let filename: String
        let bytes: Int
        let status: String
        let links: [String]
    }
    struct File: Decodable, Hashable { let id: Int; let path: String; let bytes: Int; let selected: Int }
    struct Info: Decodable { let id: String; let filename: String; let files: [File]; let links: [String] }
    struct Unrestricted: Decodable { let download: String; let filename: String; let filesize: Int?; let mimeType: String? }

    static var key: String { UserDefaults.standard.string(forKey: "realDebridApiKey").flatMap { $0.isEmpty ? nil : $0 } ?? Secrets.realDebridApiKey }
    private static let base = "https://api.real-debrid.com/rest/1.0"

    private static func request(_ path: String, form: [String: String]? = nil) async throws -> Data {
        var r = URLRequest(url: URL(string: base + path)!, timeoutInterval: 20)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let form {
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }.joined(separator: "&").data(using: .utf8)
        }
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "RealDebrid", code: (resp as? HTTPURLResponse)?.statusCode ?? -1,
                          userInfo: [NSLocalizedDescriptionKey: String(data: data, encoding: .utf8) ?? "Real-Debrid error"])
        }
        return data
    }

    static func library() async throws -> [Torrent] {
        try JSONDecoder().decode([Torrent].self, from: try await request("/torrents?limit=100")).filter { $0.status == "downloaded" }
    }

    private static let videoExt = [".mkv", ".mp4", ".m4v", ".mov", ".avi", ".ts", ".webm"]

    /// The stream for one video in a torrent: the one whose name has `match` ("S02E04"), else the biggest.
    static func stream(for t: Torrent, match: String? = nil) async throws -> Unrestricted {
        let info = try JSONDecoder().decode(Info.self, from: try await request("/torrents/info/\(t.id)"))
        let selected = info.files.filter { $0.selected == 1 }.sorted { $0.id < $1.id }
        let video = selected.enumerated().filter { _, f in videoExt.contains { f.path.lowercased().hasSuffix($0) } }
        let wanted = match.flatMap { m in video.first { $0.element.path.uppercased().replacingOccurrences(of: ".", with: " ").contains(m) } }
        guard let pick = wanted ?? video.max(by: { $0.element.bytes < $1.element.bytes }), pick.offset < info.links.count else {
            throw NSError(domain: "RealDebrid", code: 0, userInfo: [NSLocalizedDescriptionKey: "No video file in this torrent."])
        }
        let data = try await request("/unrestrict/link", form: ["link": info.links[pick.offset]])
        return try JSONDecoder().decode(Unrestricted.self, from: data)
    }

    // MARK: adding a source

    static func addMagnet(_ magnet: String) async throws -> String {
        struct Added: Decodable { let id: String }
        return try JSONDecoder().decode(Added.self, from: try await request("/torrents/addMagnet", form: ["magnet": magnet])).id
    }

    /// Selects only the video files (no samples, no extras under 50 MB).
    static func selectVideo(id: String) async throws {
        var info: Info?
        for _ in 0..<20 {   // the file list appears once the magnet is read
            info = try JSONDecoder().decode(Info.self, from: try await request("/torrents/info/\(id)"))
            if let i = info, !i.files.isEmpty { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        let ids = (info?.files ?? []).filter { f in videoExt.contains { f.path.lowercased().hasSuffix($0) } && f.bytes > 50_000_000 }.map { String($0.id) }
        _ = try await request("/torrents/selectFiles/\(id)", form: ["files": ids.isEmpty ? "all" : ids.joined(separator: ",")])
    }

    /// The torrent once it is downloaded, or nil if it is not ready within the time (not cached).
    static func waitDownloaded(id: String, within seconds: Double) async throws -> Torrent? {
        struct Status: Decodable { let id: String; let filename: String; let bytes: Int; let status: String; let links: [String] }
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            let s = try JSONDecoder().decode(Status.self, from: try await request("/torrents/info/\(id)"))
            if s.status == "downloaded" { return Torrent(id: s.id, filename: s.filename, bytes: s.bytes, status: s.status, links: s.links) }
            if ["error", "dead", "virus", "magnet_error"].contains(s.status) { return nil }
            try await Task.sleep(for: .milliseconds(300))
        }
        return nil
    }

    static func delete(id: String) async throws {
        var r = URLRequest(url: URL(string: base + "/torrents/delete/\(id)")!)
        r.httpMethod = "DELETE"
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        _ = try await URLSession.shared.data(for: r)
    }
}


/// The title's original language from TMDB ("ja", "en"), from a release name.
enum TMDBLang {
    struct Match { let id: Int; let isShow: Bool; let language: String; var imdb: String? }

    /// The most popular TMDB title of that name: its id, kind and original language.
    static func match(for filename: String) async -> Match? {
        let key = UserDefaults.standard.string(forKey: "tmdbApiKey").flatMap { $0.isEmpty ? nil : $0 } ?? Secrets.tmdbApiKey
        let title = cleanTitle(filename)
        guard !title.isEmpty, var c = URLComponents(string: "https://api.themoviedb.org/3/search/multi") else { return nil }
        c.queryItems = [.init(name: "api_key", value: key), .init(name: "query", value: title)]
        guard let url = c.url, let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let best = results.filter({ ["movie", "tv"].contains($0["media_type"] as? String ?? "") })
                .max(by: { ($0["popularity"] as? Double ?? 0) < ($1["popularity"] as? Double ?? 0) }),
              let id = best["id"] as? Int else { return nil }
        let isShow = best["media_type"] as? String == "tv"
        var m = Match(id: id, isShow: isShow, language: best["original_language"] as? String ?? "en")
        // IMDb ids are unique across films and episodes; TMDB ids are not (OpenSubtitles mixes them up)
        if let u = URL(string: "https://api.themoviedb.org/3/\(isShow ? "tv" : "movie")/\(id)/external_ids?api_key=\(key)"),
           let (d, _) = try? await URLSession.shared.data(from: u),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { m.imdb = j["imdb_id"] as? String }
        return m
    }

    static func original(for filename: String) async -> String? {
        let key = UserDefaults.standard.string(forKey: "tmdbApiKey").flatMap { $0.isEmpty ? nil : $0 } ?? Secrets.tmdbApiKey
        let title = cleanTitle(filename)
        guard !title.isEmpty, var c = URLComponents(string: "https://api.themoviedb.org/3/search/multi") else { return nil }
        c.queryItems = [.init(name: "api_key", value: key), .init(name: "query", value: title)]
        guard let url = c.url, let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { return nil }
        // the most popular title of that name (the real app knows the exact title; this is the lab's guess)
        return results.filter { ["movie", "tv"].contains($0["media_type"] as? String ?? "") }
            .max { ($0["popularity"] as? Double ?? 0) < ($1["popularity"] as? Double ?? 0) }?["original_language"] as? String
    }

    /// "[Judas] JoJo - S06E03.mkv" -> "JoJo"; "The.Drama.2026.2160p..." -> "The Drama"
    static func cleanTitle(_ n: String) -> String {
        var t = n.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "[._]", with: " ", options: .regularExpression)
        if let r = t.range(of: #"\b(S\d{1,2}E?\d{0,3}|(19|20)\d{2}|2160p|1080p|720p|4K)\b|\s-\s"#, options: [.regularExpression, .caseInsensitive]) { t = String(t[..<r.lowerBound]) }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// Track tags are ISO 639-2 ("jpn", "fre" or "fra"); TMDB gives 639-1 ("ja"). Compare as 639-1.
    static func same(_ track: String?, _ original: String) -> Bool {
        guard let track, !track.isEmpty else { return false }
        let a = Locale.LanguageCode(track.lowercased()).identifier(.alpha2) ?? track.lowercased()
        return a == original.lowercased() || (track.lowercased() == "fre" && original == "fr") || (track.lowercased() == "ger" && original == "de")
    }
}
