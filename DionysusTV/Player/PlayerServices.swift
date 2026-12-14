import Foundation
import AetherEngine

// The player's plumbing, ported from PlayerLab (proven on Goobert, 2026-12-12): Real-Debrid, the instant
// resolve from a title to a stream, the title's original language, OpenSubtitles, and watch-state sync.

/// Just enough Real-Debrid for playback.
enum PlayRD {
    struct Torrent: Decodable, Hashable { let id: String; let filename: String; let bytes: Int; let status: String; let links: [String] }
    struct File: Decodable, Hashable { let id: Int; let path: String; let bytes: Int; let selected: Int }
    struct Info: Decodable { let id: String; let filename: String; let files: [File]; let links: [String] }
    struct Stream: Decodable, Hashable { let download: String; let filename: String; let filesize: Int? }

    static var key: String { SettingsManager.shared.realDebridApiKey.isEmpty ? Secrets.realDebridApiKey : SettingsManager.shared.realDebridApiKey }
    private static let base = "https://api.real-debrid.com/rest/1.0"
    private static let videoExt = [".mkv", ".mp4", ".m4v", ".mov", ".avi", ".ts", ".webm"]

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
            throw NSError(domain: "RealDebrid", code: (resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return data
    }

    /// The stream for one video: the file whose name has `match` ("S02E04"), else the biggest.
    static func stream(for t: Torrent, match: String?) async throws -> Stream {
        let info = try JSONDecoder().decode(Info.self, from: try await request("/torrents/info/\(t.id)"))
        let selected = info.files.filter { $0.selected == 1 }.sorted { $0.id < $1.id }
        let video = selected.enumerated().filter { _, f in videoExt.contains { f.path.lowercased().hasSuffix($0) } }
        let wanted = match.flatMap { m in video.first { $0.element.path.uppercased().replacingOccurrences(of: ".", with: " ").contains(m) } }
        guard let pick = wanted ?? video.max(by: { $0.element.bytes < $1.element.bytes }), pick.offset < info.links.count else {
            throw NSError(domain: "RealDebrid", code: 0)
        }
        return try JSONDecoder().decode(Stream.self, from: try await request("/unrestrict/link", form: ["link": info.links[pick.offset]]))
    }

    static func addMagnet(_ magnet: String) async throws -> String {
        struct Added: Decodable { let id: String }
        return try JSONDecoder().decode(Added.self, from: try await request("/torrents/addMagnet", form: ["magnet": magnet])).id
    }

    /// Only the video files (no samples or extras under 50 MB).
    /// Only the file that will play: a film's largest video, an episode's own file. Selecting every video in a
    /// pack (9 files in one Spider-Man Blu-ray) asked Real-Debrid for parts it did not hold, so a copy marked ready
    /// started downloading instead of opening (2026-12-13).
    static func selectVideo(id: String, match: String? = nil) async throws {
        var info: Info?
        for _ in 0..<20 {
            info = try JSONDecoder().decode(Info.self, from: try await request("/torrents/info/\(id)"))
            if let i = info, !i.files.isEmpty { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        let videos = (info?.files ?? []).filter { f in videoExt.contains { f.path.lowercased().hasSuffix($0) } && f.bytes > 50_000_000 }
        let mine = match.flatMap { m in videos.first { $0.path.uppercased().replacingOccurrences(of: ".", with: " ").contains(m) } }
        let one = mine ?? (match == nil ? videos.max { $0.bytes < $1.bytes } : nil)
        let ids = (one.map { [$0] } ?? videos).map { String($0.id) }
        _ = try await request("/torrents/selectFiles/\(id)", form: ["files": ids.isEmpty ? "all" : ids.joined(separator: ",")])
    }

    /// The torrent once downloaded, or nil if it is not ready in time (not cached).
    static func waitDownloaded(id: String, within seconds: Double) async throws -> Torrent? {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            let s = try JSONDecoder().decode(Torrent.self, from: try await request("/torrents/info/\(id)"))
            if s.status == "downloaded" { return s }
            if ["error", "dead", "virus", "magnet_error"].contains(s.status) { return nil }
            try await Task.sleep(for: .milliseconds(300))
        }
        return nil
    }

    static func delete(id: String) async {
        var r = URLRequest(url: URL(string: base + "/torrents/delete/\(id)")!)
        r.httpMethod = "DELETE"
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: r)
    }
}

/// From a title (and episode) to a playing stream: Smart Get picks, Real-Debrid adds, a cached one plays at once,
/// otherwise the next instant source. Also keeps the other candidates, for the 1080p/4K switch.
enum PlayResolve {
    struct Candidate: Hashable { let name: String; let magnet: String; let cached: Bool; let size: String?; let quality: String? }
    struct Resolved { let stream: PlayRD.Stream; let chosen: Candidate; let match: String?; let candidates: [Candidate] }

    private struct Reply: Decodable {
        struct Source: Decodable { let name: String; let magnet: String?; let rdCached: Bool?; let size: String?; let quality: String? }
        struct Pick: Decodable { let pickId: String?; let backupId: String? }
        let sources: [Source]?
        let pick: Pick?
    }

    /// `progress` goes 0 to 1 through the steps, for the sphere's swell on a cold start.
    static func run(_ req: PlayRequest, progress: @escaping @MainActor (Double) -> Void) async throws -> Resolved {
        // the exact title, by id: the server does not guess by name
        var body: [String: Any] = ["said": "play \(req.item.title)", "title": req.item.title,
                                   "tmdb_id": req.item.id, "media_type": req.item.isShow ? "tv" : "movie"]
        if let s = req.season { body["season"] = s }
        if let e = req.episode { body["episode"] = e }
        if !req.item.isShow, !req.item.year.isEmpty { body["year"] = req.item.year }
        var r = URLRequest(url: URL(string: "https://dionysus-server-py-production.up.railway.app/api/v1/assist/get")!, timeoutInterval: 30)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(PlayRD.key, forHTTPHeaderField: "X-RD-Token")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: r)
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        let reply = try dec.decode(Reply.self, from: data)
        await progress(0.35)
        let all = (reply.sources ?? []).compactMap { s in s.magnet.map { Candidate(name: s.name, magnet: $0, cached: s.rdCached == true, size: s.size, quality: s.quality) } }
            .filter { !Theatrical.matches($0.name) }
        let lead = [req.source, reply.pick?.pickId, reply.pick?.backupId].compactMap { $0 }
        var order = lead.compactMap { id in all.first { $0.magnet == id } } + all.filter { $0.cached && !lead.contains($0.magnet) }
        // the chosen source even when this search did not list it
        if let m = req.source, !order.contains(where: { $0.magnet == m }) { order.insert(Candidate(name: "Chosen", magnet: m, cached: true, size: nil, quality: nil), at: 0) }
        guard !order.isEmpty else { throw PlayError.noSources }
        let match = req.season.flatMap { s in req.episode.map { String(format: "S%02dE%02d", s, $0) } }
        for (i, c) in order.prefix(4).enumerated() {
            if let s = try? await open(c, match: match) {
                await progress(0.85)
                return Resolved(stream: s, chosen: c, match: match, candidates: all)
            }
            await progress(0.35 + 0.12 * Double(i + 1))
        }
        throw PlayError.notInstant
    }

    /// One candidate to a stream link, or nil if it is not cached on Real-Debrid.
    static func open(_ c: Candidate, match: String?) async throws -> PlayRD.Stream? {
        let id = try await PlayRD.addMagnet(c.magnet)
        try await PlayRD.selectVideo(id: id, match: match)
        guard let t = try await PlayRD.waitDownloaded(id: id, within: 6) else { await PlayRD.delete(id: id); return nil }
        return try await PlayRD.stream(for: t, match: match)
    }

    /// The candidate of the other quality (4K for 1080p, 1080p for 4K), cached first.
    static func other(than chosen: Candidate, in all: [Candidate]) -> Candidate? {
        let is4K = { (c: Candidate) in (c.quality ?? c.name).range(of: #"2160|4K|UHD"#, options: [.regularExpression, .caseInsensitive]) != nil }
        let want = !is4K(chosen)
        return all.filter { $0.magnet != chosen.magnet && is4K($0) == want }.sorted { ($0.cached ? 1 : 0) > ($1.cached ? 1 : 0) }.first
    }
}

enum PlayError: LocalizedError {
    case noSources, notInstant
    var errorDescription: String? { self == .noSources ? "No sources" : "Not instant" }
}

/// The title's original language and IMDb id from TMDB (the rule: original audio, full English subtitles).
enum PlayLang {
    struct Facts { let language: String; let imdb: String? }
    static func facts(for item: MediaItem) async -> Facts {
        let kind = item.isShow ? "tv" : "movie", key = SettingsManager.shared.tmdbApiKey
        var lang = "en", imdb: String?
        if let u = URL(string: "https://api.themoviedb.org/3/\(kind)/\(item.id)?api_key=\(key)&append_to_response=external_ids"),
           let (d, _) = try? await URLSession.shared.data(from: u),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            lang = j["original_language"] as? String ?? "en"
            imdb = (j["external_ids"] as? [String: Any])?["imdb_id"] as? String ?? j["imdb_id"] as? String
        }
        return Facts(language: lang, imdb: imdb)
    }

    /// Tracks are ISO 639-2 ("jpn", "fre"); TMDB gives 639-1 ("ja"). Compare as 639-1.
    static func same(_ track: String?, _ original: String) -> Bool {
        guard let track, !track.isEmpty else { return false }
        let a = Locale.LanguageCode(track.lowercased()).identifier(.alpha2) ?? track.lowercased()
        return a == original.lowercased() || (track.lowercased() == "fre" && original == "fr") || (track.lowercased() == "ger" && original == "de")
    }

    static func name(_ code: String?) -> String {
        guard let code, !code.isEmpty, code != "und" else { return "Unknown" }
        let a = Locale.LanguageCode(code.lowercased()).identifier(.alpha2) ?? code
        return Locale.current.localizedString(forLanguageCode: a) ?? code.uppercased()
    }
}

/// OpenSubtitles.com, for a file with no full English track: the same release by hash first, then the most downloaded.
enum PlaySubs {
    private static let base = "https://api.opensubtitles.com/api/v1"
    private struct Search: Decodable {
        struct Item: Decodable { let attributes: Attr }
        struct Attr: Decodable {
            let downloadCount: Int?; let release: String?; let moviehashMatch: Bool?
            let hearingImpaired: Bool?; let foreignPartsOnly: Bool?; let files: [F]; let featureDetails: Feature?
        }
        struct Feature: Decodable { let tmdbId: Int?; let parentTmdbId: Int?; let imdbId: Int?; let parentImdbId: Int?; let featureType: String? }
        struct F: Decodable { let fileId: Int }
        let data: [Item]
    }
    private struct Download: Decodable { let link: String }
    struct Found { let url: URL; let release: String; let byHash: Bool }
    /// One English subtitle on offer, best first (a hash match, then not hearing-impaired, then downloads).
    struct Offer: Identifiable, Hashable { let id: Int; let release: String; let byHash: Bool; let hearingImpaired: Bool }

    /// The choices, without downloading any (a download counts against the daily quota; a search does not).
    static func offers(item: MediaItem, imdb: String?, season: Int?, episode: Int?, stream: URL, size: Int?) async -> [Offer] {
        guard let usable = await search(item: item, imdb: imdb, season: season, episode: episode, stream: stream, size: size) else { return [] }
        var seen = Set<String>()
        return usable.sorted { score($0) > score($1) }.compactMap { a -> Offer? in
            guard let f = a.files.first, seen.insert((a.release ?? "") + (a.hearingImpaired == true ? "hi" : "")).inserted else { return nil }
            return Offer(id: f.fileId, release: a.release ?? "Subtitle", byHash: a.moviehashMatch == true, hearingImpaired: a.hearingImpaired == true)
        }.prefix(8).map { $0 }
    }
    /// The file for one offer.
    static func fetch(_ o: Offer) async -> URL? {
        var r = URLRequest(url: URL(string: base + "/download")!)
        r.httpMethod = "POST"
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["file_id": o.id, "sub_format": "srt"])
        guard let dl: Download = try? await call(r) else { return nil }
        return URL(string: dl.link)
    }

    private static func search(item: MediaItem, imdb: String?, season: Int?, episode: Int?, stream: URL, size: Int?) async -> [Search.Attr]? {
        let imdbNumber = imdb.map { $0.replacingOccurrences(of: "tt", with: "") }
        var hash: String?
        if let size { hash = try? await movieHash(url: stream, size: size) }
        var c = URLComponents(string: base + "/subtitles")!
        var q: [URLQueryItem] = [.init(name: "languages", value: "en")]
        if item.isShow {
            q.append(imdbNumber.map { .init(name: "parent_imdb_id", value: $0) } ?? .init(name: "parent_tmdb_id", value: String(item.id)))
            if let season { q.append(.init(name: "season_number", value: String(season))) }
            if let episode { q.append(.init(name: "episode_number", value: String(episode))) }
        } else {
            q.append(imdbNumber.map { .init(name: "imdb_id", value: $0) } ?? .init(name: "tmdb_id", value: String(item.id)))
        }
        if let hash { q.append(.init(name: "moviehash", value: hash)) }
        c.queryItems = q.sorted { $0.name < $1.name }
        var sreq = URLRequest(url: c.url!); sreq.cachePolicy = .reloadIgnoringLocalCacheData
        guard let search: Search = try? await call(sreq) else { return nil }
        return search.data.map(\.attributes).filter { a in
            a.foreignPartsOnly != true && !a.files.isEmpty && a.featureDetails?.featureType == (item.isShow ? "Episode" : "Movie")
                && (imdbNumber.flatMap(Int.init).map { a.featureDetails?.imdbId == $0 || a.featureDetails?.parentImdbId == $0 }
                    ?? (a.featureDetails?.tmdbId == item.id || a.featureDetails?.parentTmdbId == item.id))
        }
    }

    static func find(item: MediaItem, imdb: String?, season: Int?, episode: Int?, stream: URL, size: Int?) async -> Found? {
        guard let usable = await search(item: item, imdb: imdb, season: season, episode: episode, stream: stream, size: size) else { return nil }
        guard let best = usable.max(by: { score($0) < score($1) }), let file = best.files.first else { return nil }
        var r = URLRequest(url: URL(string: base + "/download")!)
        r.httpMethod = "POST"
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["file_id": file.fileId, "sub_format": "srt"])
        guard let dl: Download = try? await call(r), let url = URL(string: dl.link) else { return nil }
        return Found(url: url, release: best.release ?? "", byHash: best.moviehashMatch == true)
    }

    private static func score(_ a: Search.Attr) -> (Int, Int, Int) {
        (a.moviehashMatch == true ? 1 : 0, a.hearingImpaired == true ? 0 : 1, a.downloadCount ?? 0)
    }

    private static func call<T: Decodable>(_ req: URLRequest) async throws -> T {
        var r = req
        r.setValue(Secrets.openSubtitlesApiKey, forHTTPHeaderField: "Api-Key")
        r.setValue("Dionysus v1", forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw NSError(domain: "OpenSubtitles", code: (resp as? HTTPURLResponse)?.statusCode ?? -1) }
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        return try dec.decode(T.self, from: data)
    }

    /// The size plus the 64-bit sum of the first and last 64 KB, by two range requests.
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
                for i in 0..<(raw.count / 8) { sum &+= UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: i * 8, as: UInt64.self)) }
            }
        }
        return String(format: "%016llx", sum)
    }
}

/// Subtitle Auto timing: aligns cues to detected speech (the ffsubsync/alass approach). It needs the audio, so it
/// belongs on the server; until that exists, it finds no offset.
protocol SubtitleAligner { func offset(stream: URL, subtitle: URL?) async -> Double? }
struct ServerAligner: SubtitleAligner {
    func offset(stream: URL, subtitle: URL?) async -> Double? { nil }
}

/// Watch state to the Dionysus server: progress every 10 s, on pause and on exit; the live socket for the watch
/// (state out at most once a second, commands in).
@MainActor
final class PlaySync {
    private let base = "https://dionysus-server-py-production.up.railway.app/api/v1/sync"
    private var socket: URLSessionWebSocketTask?
    private var lastPut = Date.distantPast, lastState = Date.distantPast
    var onCommand: (([String: Any]) -> Void)?
    let req: PlayRequest

    init(req: PlayRequest) { self.req = req }

    private var media: [String: Any] {
        var m: [String: Any] = ["tmdb_id": req.item.id, "media_type": req.item.isShow ? "tv" : "movie", "title": req.item.title]
        if let s = req.season { m["season"] = s }
        if let e = req.episode { m["episode"] = e }
        return m
    }
    private var itemKey: String {
        req.item.isShow ? "tv:\(req.item.id):s\(req.season ?? 0):e\(req.episode ?? 0)" : "movie:\(req.item.id)"
    }

    /// Where this item was left, from the server.
    /// The saved spot and the film's length, so the bar can be drawn filled before the engine knows the length.
    private(set) var savedLength: Double?
    func resumePosition() async -> Double? {
        guard let url = URL(string: base + "/progress?since=0") else { return nil }
        var r = URLRequest(url: url); r.setValue("Bearer \(Secrets.syncToken)", forHTTPHeaderField: "Authorization")
        guard let (d, _) = try? await URLSession.shared.data(for: r),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let items = j["items"] as? [[String: Any]],
              let row = items.first(where: { $0["item_key"] as? String == itemKey }),
              let p = row["position_s"] as? Double, let dur = row["duration_s"] as? Double, dur > 0 else { return nil }
        savedLength = dur
        // nearly finished counts as finished: start over
        return p / dur > 0.92 ? nil : max(0, p - 3)
    }

    func connect() {
        guard socket == nil, var c = URLComponents(string: base.replacingOccurrences(of: "https", with: "wss") + "/live") else { return }
        c.queryItems = [.init(name: "token", value: Secrets.syncToken), .init(name: "device", value: "tv"), .init(name: "role", value: "player")]
        guard let url = c.url else { return }
        let t = URLSession.shared.webSocketTask(with: url)
        socket = t
        t.resume()
        listen()
    }

    private func listen() {
        socket?.receive { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                if case .success(.string(let s)) = result,
                   let j = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any], j["type"] as? String == "command" {
                    self.onCommand?(j)
                }
                if case .failure = result { self.socket = nil; return }
                self.listen()
            }
        }
    }

    func update(position: Double, duration: Double, playing: Bool, force: Bool = false, final: Bool = false) {
        guard duration > 0 else { return }
        let now = Date()
        if force || now.timeIntervalSince(lastState) >= 1, let socket {
            lastState = now
            var m = media; m["type"] = "state"; m["position_s"] = position; m["duration_s"] = duration; m["playing"] = playing; m["final"] = final
            if let d = try? JSONSerialization.data(withJSONObject: m), let s = String(data: d, encoding: .utf8) { socket.send(.string(s)) { _ in } }
        }
        if force || now.timeIntervalSince(lastPut) >= 10 {
            lastPut = now
            var m = media
            m["position_s"] = position; m["duration_s"] = duration; m["device"] = "tv"
            m["updated_ms"] = Int(now.timeIntervalSince1970 * 1000); m["source"] = "dionysus-tv"
            guard let url = URL(string: base + "/progress"), let body = try? JSONSerialization.data(withJSONObject: m) else { return }
            var r = URLRequest(url: url)
            r.httpMethod = "PUT"
            r.setValue("Bearer \(Secrets.syncToken)", forHTTPHeaderField: "Authorization")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = body
            Task { _ = try? await URLSession.shared.data(for: r) }
        }
    }

    func close() { socket?.cancel(with: .normalClosure, reason: nil); socket = nil }
}
