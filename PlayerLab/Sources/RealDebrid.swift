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

    /// The stream for the biggest video in a torrent (the film, or the first episode of a pack).
    static func stream(for t: Torrent) async throws -> Unrestricted {
        let info = try JSONDecoder().decode(Info.self, from: try await request("/torrents/info/\(t.id)"))
        let selected = info.files.filter { $0.selected == 1 }.sorted { $0.id < $1.id }
        let video = selected.enumerated().filter { _, f in [".mkv", ".mp4", ".m4v", ".mov", ".avi", ".ts", ".webm"].contains { f.path.lowercased().hasSuffix($0) } }
        guard let pick = video.max(by: { $0.element.bytes < $1.element.bytes }), pick.offset < info.links.count else {
            throw NSError(domain: "RealDebrid", code: 0, userInfo: [NSLocalizedDescriptionKey: "No video file in this torrent."])
        }
        let data = try await request("/unrestrict/link", form: ["link": info.links[pick.offset]])
        return try JSONDecoder().decode(Unrestricted.self, from: data)
    }
}


/// The title's original language from TMDB ("ja", "en"), from a release name.
enum TMDBLang {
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
