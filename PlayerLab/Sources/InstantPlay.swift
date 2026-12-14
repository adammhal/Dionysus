import Foundation

/// Test 2: words in, video playing. Smart Get picks the source, Real-Debrid adds it, and if it is cached
/// it plays at once. If it is not cached, the next instant source is tried. Every step is timed.
enum InstantPlay {
    struct Source: Decodable { let name: String; let magnet: String?; let rdCached: Bool?; let size: String?; let quality: String? }
    struct Pick: Decodable { let pickId: String?; let backupId: String?; let reason: String?; let by: String? }
    struct Reply: Decodable { let sources: [Source]?; let pick: Pick?; let timings: [String: Double]? }

    struct Result {
        let torrent: RD.Torrent
        let match: String?          // "S02E04" for an episode inside a pack
        let steps: [(String, Double)]
        let tried: Int
        let chosen: String
    }

    static func run(_ words: String) async throws -> Result {
        var steps: [(String, Double)] = []
        func lap<T>(_ name: String, _ work: () async throws -> T) async rethrows -> T {
            let t0 = Date(); let v = try await work(); steps.append((name, Date().timeIntervalSince(t0))); return v
        }
        // "the bear s02e04" -> title, season, episode
        var title = words, season: Int?, episode: Int?
        if let m = words.range(of: #"(?i)\bs(\d{1,2})e(\d{1,3})\b"#, options: .regularExpression) {
            let tag = words[m].uppercased().dropFirst()
            let parts = tag.split(separator: "E")
            season = Int(parts[0]); episode = parts.count > 1 ? Int(parts[1]) : nil
            title = words.replacingCharacters(in: m, with: "").trimmingCharacters(in: .whitespaces)
        }
        var body: [String: Any] = ["said": "add \(words)", "title": title]
        if let season { body["season"] = season }
        if let episode { body["episode"] = episode }

        let reply: Reply = try await lap("Smart Get (search and pick)") {
            var r = URLRequest(url: URL(string: "https://dionysus-server-py-production.up.railway.app/api/v1/assist/get")!, timeoutInterval: 30)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue(RD.key, forHTTPHeaderField: "X-RD-Token")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, _) = try await URLSession.shared.data(for: r)
            let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
            return try dec.decode(Reply.self, from: data)
        }
        let all = (reply.sources ?? []).filter { $0.magnet != nil }
        // the pick, its backup, then every other instant source in the server's order
        let lead = [reply.pick?.pickId, reply.pick?.backupId].compactMap { $0 }
        let order = lead.compactMap { id in all.first { $0.magnet == id } } + all.filter { $0.rdCached == true && !lead.contains($0.magnet!) }
        guard !order.isEmpty else { throw NSError(domain: "Lab", code: 1, userInfo: [NSLocalizedDescriptionKey: "No sources found."]) }

        let match = season.flatMap { s in episode.map { String(format: "S%02dE%02d", s, $0) } }
        for (i, s) in order.prefix(4).enumerated() {
            let id = try await lap("Add to Real-Debrid (\(i + 1))") { try await RD.addMagnet(s.magnet!) }
            try await lap("Select the video (\(i + 1))") { try await RD.selectVideo(id: id) }
            // cached torrents are "downloaded" almost at once; anything else is not instant
            let ready = try await lap("Wait for cached (\(i + 1))") { try await RD.waitDownloaded(id: id, within: 6) }
            if let ready {
                return Result(torrent: ready, match: match, steps: steps, tried: i + 1, chosen: s.name)
            }
            try? await RD.delete(id: id)
        }
        throw NSError(domain: "Lab", code: 2, userInfo: [NSLocalizedDescriptionKey: "None of the first four sources was cached."])
    }
}
