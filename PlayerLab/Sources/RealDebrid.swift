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
