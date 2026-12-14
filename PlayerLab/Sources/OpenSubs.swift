import Foundation

/// OpenSubtitles.com: English subtitles for a file that has none. The best match is the one made for this
/// exact release (same file hash), then the most downloaded for the title and episode.
enum OpenSubs {
    private static let base = "https://api.opensubtitles.com/api/v1"
    private static let agent = "DionysusLab v0.1"

    struct Found { let url: URL; let release: String; let byHash: Bool; let steps: [(String, Double)] }

    private struct Search: Decodable {
        struct Item: Decodable { let attributes: Attr }
        struct Attr: Decodable {
            let language: String?; let downloadCount: Int?; let release: String?; let moviehashMatch: Bool?
            let hearingImpaired: Bool?; let foreignPartsOnly: Bool?; let files: [F]
            let featureDetails: Feature?
        }
        struct Feature: Decodable { let tmdbId: Int?; let parentTmdbId: Int?; let imdbId: Int?; let parentImdbId: Int?; let featureType: String?; let title: String? }
        struct F: Decodable { let fileId: Int }
        let data: [Item]
    }
    private struct Download: Decodable { let link: String }

    static func find(tmdbID: Int, imdb: String?, isShow: Bool, season: Int?, episode: Int?, stream: URL, size: Int?) async throws -> Found? {
        let imdbNumber = imdb.map { $0.replacingOccurrences(of: "tt", with: "") }
        var steps: [(String, Double)] = []
        var t0 = Date()
        var hash: String?
        if let size { hash = try? await movieHash(url: stream, size: size) }
        steps.append(("File hash", Date().timeIntervalSince(t0)))

        var c = URLComponents(string: base + "/subtitles")!
        var q: [URLQueryItem] = [.init(name: "languages", value: "en")]
        if isShow {
            q.append(imdbNumber.map { .init(name: "parent_imdb_id", value: $0) } ?? .init(name: "parent_tmdb_id", value: String(tmdbID)))
            if let season { q.append(.init(name: "season_number", value: String(season))) }
            if let episode { q.append(.init(name: "episode_number", value: String(episode))) }
        } else {
            q.append(imdbNumber.map { .init(name: "imdb_id", value: $0) } ?? .init(name: "tmdb_id", value: String(tmdbID)))
        }
        if let hash { q.append(.init(name: "moviehash", value: hash)) }
        c.queryItems = q.sorted { $0.name < $1.name }   // the API asks for sorted parameters
        t0 = Date()
        var sreq = URLRequest(url: c.url!)
        sreq.cachePolicy = .reloadIgnoringLocalCacheData
        let search: Search = try await call(sreq)
        steps.append(("Search", Date().timeIntervalSince(t0)))
        // only subtitles for this title: a hash can match a different upload, and a loose search drifts
        let usable = search.data.map(\.attributes).filter { a in
            a.foreignPartsOnly != true && !a.files.isEmpty
                && a.featureDetails?.featureType == (isShow ? "Episode" : "Movie")
                && (imdbNumber.flatMap(Int.init).map { a.featureDetails?.imdbId == $0 || a.featureDetails?.parentImdbId == $0 }
                    ?? (a.featureDetails?.tmdbId == tmdbID || a.featureDetails?.parentTmdbId == tmdbID))
        }
        guard let best = usable.max(by: { score($0) < score($1) }), let file = best.files.first else { return nil }

        t0 = Date()
        var r = URLRequest(url: URL(string: base + "/download")!)
        r.httpMethod = "POST"
        r.httpBody = try JSONSerialization.data(withJSONObject: ["file_id": file.fileId, "sub_format": "srt"])
        let dl: Download = try await call(r)
        steps.append(("Download link", Date().timeIntervalSince(t0)))
        guard let url = URL(string: dl.link) else { return nil }
        return Found(url: url, release: best.release ?? "", byHash: best.moviehashMatch == true, steps: steps)
    }

    /// Same release first, then not hearing-impaired, then the most downloaded.
    private static func score(_ a: Search.Attr) -> (Int, Int, Int) {
        (a.moviehashMatch == true ? 1 : 0, a.hearingImpaired == true ? 0 : 1, a.downloadCount ?? 0)
    }

    private static func call<T: Decodable>(_ url: URL) async throws -> T { try await call(URLRequest(url: url)) }
    private static func call<T: Decodable>(_ req: URLRequest) async throws -> T {
        var r = req
        r.setValue(key, forHTTPHeaderField: "Api-Key")
        r.setValue(agent, forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw NSError(domain: "OpenSubtitles", code: (resp as? HTTPURLResponse)?.statusCode ?? -1,
                          userInfo: [NSLocalizedDescriptionKey: "OpenSubtitles: " + (String(data: data.prefix(200), encoding: .utf8) ?? "error")])
        }
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        return try dec.decode(T.self, from: data)
    }

    private static var key: String { Secrets.openSubtitlesApiKey }

    /// OpenSubtitles' hash: the size plus the 64-bit little-endian sum of the first and last 64 KB.
    /// Two range requests against the stream; no download of the file.
    static func movieHash(url: URL, size: Int) async throws -> String {
        let chunk = 65536
        func bytes(_ from: Int) async throws -> Data {
            var r = URLRequest(url: url, timeoutInterval: 15)
            r.setValue("bytes=\(from)-\(from + chunk - 1)", forHTTPHeaderField: "Range")
            return try await URLSession.shared.data(for: r).0
        }
        async let head = bytes(0)
        async let tail = bytes(max(0, size - chunk))
        var sum = UInt64(size)
        for d in try await [head, tail] {
            d.withUnsafeBytes { raw in
                let n = raw.count / 8
                for i in 0..<n { sum &+= UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: i * 8, as: UInt64.self)) }
            }
        }
        return String(format: "%016llx", sum)
    }
}
