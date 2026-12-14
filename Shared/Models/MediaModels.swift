import Foundation
import SwiftUI
import UIKit

struct MovieResponse: Codable {
    let results: [Movie]
}

struct TVShowResponse: Codable {
    let results: [TVShow]
}

protocol Media: Codable, Identifiable, Hashable {
    var id: Int { get }
    var overview: String { get }
    var posterPath: String? { get }
    var backdropPath: String? { get }
    var voteAverage: Double { get }
    var title: String { get }
    var releaseDate: String? { get }
}

struct Movie: Media {
    let id: Int
    let title: String
    let overview: String
    let posterPath: String?
    let backdropPath: String?
    let voteAverage: Double
    let releaseDate: String?

    // Explicit CodingKeys to ensure correct mapping
    enum CodingKeys: String, CodingKey {
        case id
        case title
        case overview
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case voteAverage = "vote_average" // Map snake_case
        case releaseDate = "release_date"
    }
}

struct TVShow: Media {
    let id: Int
    let name: String
    let overview: String
    let posterPath: String?
    let backdropPath: String?
    let voteAverage: Double
    let firstAirDate: String?

    var title: String { name }
    var releaseDate: String? { firstAirDate }

    // Explicit CodingKeys to ensure correct mapping
    enum CodingKeys: String, CodingKey {
        case id
        case name
        case overview
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case voteAverage = "vote_average" // Map snake_case
        case firstAirDate = "first_air_date"
    }
}

enum MediaItem: Identifiable, Hashable {
    case movie(Movie)
    case tvShow(TVShow)

    var id: Int {
        switch self {
        case .movie(let movie): return movie.id
        case .tvShow(let show): return show.id
        }
    }

    var underlyingMedia: any Media {
        switch self {
        case .movie(let movie): return movie
        case .tvShow(let show): return show
        }
    }
}

struct VideoResponse: Codable {
    let results: [Video]
}

struct Video: Codable, Identifiable {
    let id: String
    let key: String
    let site: String
    let type: String

    var youtubeURL: URL? {
        guard site == "YouTube" else { return nil }
        return URL(string: "https://www.youtube.com/watch?v=\(key)")
    }
}

struct TorrentResponse: Codable {
    let data: [Torrent]
    let rdCachedCount: Int?
}

struct ExternalIds: Codable {
    let imdbId: String?
    enum CodingKeys: String, CodingKey {
        case imdbId = "imdb_id"
    }
}

struct Torrent: Codable, Identifiable, Hashable {
    var id: String { magnet ?? name }
    let name: String
    let size: String?
    let seeders: String?
    let leechers: String?
    let magnet: String?
    let quality: String?
    let provider: String?
    // Real-Debrid cache flag from the backend. true = cached (safe to add),
    // false = not cached, nil = unknown (no RD token sent or hash unresolvable).
    let rdCached: Bool?
    // Torrentio's index of the target video file within the torrent, if known.
    let fileIdx: Int?
    // Info-hash provided directly by the backend; preferred over magnet parsing.
    private let providedInfoHash: String?

    init(name: String, size: String?, seeders: String?, leechers: String?, magnet: String?, quality: String?, provider: String?, rdCached: Bool? = nil, fileIdx: Int? = nil, providedInfoHash: String? = nil) {
            self.name = name
            self.size = size
            self.seeders = seeders
            self.leechers = leechers
            self.magnet = magnet
            self.quality = quality
            self.provider = provider
            self.rdCached = rdCached
            self.fileIdx = fileIdx
            self.providedInfoHash = providedInfoHash
        }

    enum CodingKeys: String, CodingKey {
        case name, size, seeders, leechers, magnet, quality, provider
        case rdCached, fileIdx
        case providedInfoHash = "infoHash"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        name = try container.decode(String.self, forKey: .name)
        size = try container.decodeIfPresent(String.self, forKey: .size)
        magnet = try container.decodeIfPresent(String.self, forKey: .magnet)
        quality = try container.decodeIfPresent(String.self, forKey: .quality)
        provider = try container.decodeIfPresent(String.self, forKey: .provider)
        rdCached = try container.decodeIfPresent(Bool.self, forKey: .rdCached)
        fileIdx = try container.decodeIfPresent(Int.self, forKey: .fileIdx)
        providedInfoHash = try container.decodeIfPresent(String.self, forKey: .providedInfoHash)?.lowercased()

        do {
            seeders = try container.decodeIfPresent(String.self, forKey: .seeders)
        } catch {
            if let intValue = try? container.decodeIfPresent(Int.self, forKey: .seeders) {
                seeders = String(intValue)
            } else {
                seeders = nil
            }
        }

        do {
            leechers = try container.decodeIfPresent(String.self, forKey: .leechers)
        } catch {
            if let intValue = try? container.decodeIfPresent(Int.self, forKey: .leechers) {
                leechers = String(intValue)
            } else {
                leechers = nil
            }
        }
    }


    var infoHash: String? {
        if let providedInfoHash, !providedInfoHash.isEmpty { return providedInfoHash }
        guard let magnet = magnet,
              let range = magnet.range(of: "urn:btih:") else { return nil }
        let hashStartIndex = range.upperBound
        let remainingString = magnet[hashStartIndex...]
        let hashEndIndex = remainingString.firstIndex(of: "&") ?? remainingString.endIndex
        return String(remainingString[..<hashEndIndex]).lowercased()
    }

    var formattedSize: String {
        guard let size = size else { return "N/A" }
        if let gbRange = size.range(of: "GB") {
            return String(size[..<gbRange.upperBound])
        }
        if let mbRange = size.range(of: "MB") {
            return String(size[..<mbRange.upperBound])
        }
        return size
    }
}

struct TVShowDetails: Codable {
    let id: Int
    let name: String
    let numberOfSeasons: Int
    let numberOfEpisodes: Int?
    let seasons: [SeasonSummary]

     enum CodingKeys: String, CodingKey {
         case id, name, seasons
         case numberOfSeasons = "number_of_seasons"
         case numberOfEpisodes = "number_of_episodes"
     }
}

struct SeasonSummary: Codable, Identifiable {
    let id: Int
    let seasonNumber: Int
    let episodeCount: Int?

     enum CodingKeys: String, CodingKey {
        case id
        case seasonNumber = "season_number"
        case episodeCount = "episode_count"
    }
}

struct SeasonDetails: Codable {
    let id: String // Keep if API returns "_id" as string
    let episodes: [Episode]
    let seasonNumber: Int? // Add if needed

    enum CodingKeys: String, CodingKey {
        case id = "_id" // Maps the JSON key "_id" to Swift property "id"
        case episodes
        case seasonNumber = "season_number" // Map if needed
    }
}

struct Episode: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let episodeNumber: Int
    let seasonNumber: Int
    var overview: String? = nil
    var stillPath: String? = nil
    var runtime: Int? = nil
    var airDate: String? = nil

     enum CodingKeys: String, CodingKey {
        case id, name
        case airDate = "air_date"
        case episodeNumber = "episode_number"
        case seasonNumber = "season_number"
        case overview, runtime
        case stillPath = "still_path"
    }
}

struct Genre: Identifiable, Hashable {
    let id: Int
    let name: String
}

struct RealDebridAddTorrentResponse: Codable {
    let id: String
    let uri: String
}

struct RealDebridTorrent: Codable, Identifiable {
    let id: String
    let filename: String
    let hash: String
    let bytes: Int
    let status: String
    var progress: Double? = nil
    var speed: Int? = nil
    var seeders: Int? = nil
    var added: String? = nil
}

extension RealDebridTorrent {
    var isFailed: Bool {
        ["error", "dead", "virus", "magnet_error"].contains(status)
    }
    var isStuck: Bool {
        status == "waiting_files_selection"
    }
    var statusLabel: String {
        switch status {
        case "downloaded":     return "Ready"
        case "downloading":    return "Downloading"
        case "queued":         return "Queued"
        case "compressing":    return "Compressing"
        case "uploading":      return "Uploading"
        case "waiting_files_selection": return "Stuck — files not selected"
        case "magnet_conversion":       return "Resolving magnet"
        case "error":          return "Failed — re-add recommended"
        case "dead":           return "Dead torrent — no seeders"
        case "virus":          return "Blocked — flagged as malware"
        case "magnet_error":   return "Invalid magnet link"
        default:               return status
        }
    }
    var statusColor: Color {
        if isFailed { return .red }
        if isStuck  { return .orange }
        switch status {
        case "downloaded": return .green
        case "downloading", "queued", "compressing", "uploading": return .blue
        default: return .secondary
        }
    }
}

struct RealDebridFile: Codable, Identifiable, Hashable {
    let id: Int
    let path: String
    let bytes: Int
    let selected: Int
}

extension RealDebridFile {
    private static let subtitleExtensions: Set<String> = [
        ".srt", ".vtt", ".ass", ".ssa", ".sub", ".idx", ".smi", ".ttml", ".sup"
    ]

    var isSubtitle: Bool {
        let lower = path.lowercased()
        return RealDebridFile.subtitleExtensions.contains { lower.hasSuffix($0) }
    }

    var isRarRelated: Bool {
        let lower = path.lowercased()
        // Only flag actual archive files — .nfo/.sfv appear in non-RAR scene releases too
        if lower.hasSuffix(".rar") { return true }
        // Match .r00–.r99 multi-part RAR extensions
        let ext = (lower as NSString).pathExtension
        if ext.count == 3, ext.hasPrefix("r"), ext.dropFirst().allSatisfy(\.isNumber) { return true }
        return false
    }

    var subtitleLanguage: String? {
        guard isSubtitle else { return nil }
        let base = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent.lowercased()
        let parts = base.components(separatedBy: CharacterSet(charactersIn: "._- "))
        let map: [String: String] = [
            "english": "English", "eng": "English", "en": "English",
            "french": "French", "fre": "French", "fra": "French", "fr": "French",
            "spanish": "Spanish", "spa": "Spanish", "es": "Spanish",
            "german": "German", "ger": "German", "deu": "German", "de": "German",
            "portuguese": "Portuguese", "por": "Portuguese", "pt": "Portuguese",
            "italian": "Italian", "ita": "Italian", "it": "Italian",
            "dutch": "Dutch", "nld": "Dutch", "nl": "Dutch",
            "japanese": "Japanese", "jpn": "Japanese", "ja": "Japanese",
            "korean": "Korean", "kor": "Korean", "ko": "Korean",
            "chinese": "Chinese", "chi": "Chinese", "zho": "Chinese", "zh": "Chinese",
            "arabic": "Arabic", "ara": "Arabic", "ar": "Arabic",
            "russian": "Russian", "rus": "Russian", "ru": "Russian",
        ]
        return parts.compactMap { map[$0] }.first
    }
}

struct RealDebridTorrentInfo: Codable, Identifiable {
    let id: String
    let filename: String
    let hash: String
    let bytes: Int
    let status: String
    let links: [String]
    let files: [RealDebridFile]
    /// Download progress 0 to 100, bytes per second, and peers, while Real-Debrid is downloading.
    var progress: Double? = nil
    var speed: Int? = nil
    var seeders: Int? = nil
}

struct RealDebridUnrestrictResponse: Codable {
    let id: String
    let filename: String
    let mimeType: String
    let download: String
    let streamable: Int

    var isPlayable: Bool { mimeType.hasPrefix("video/") }
}

struct RealDebridSubtitleTrack: Codable {
    let lang: String?
    let lang_iso: String?
}

struct RealDebridMediaDetails: Codable {
    let subtitles: [String: RealDebridSubtitleTrack]?
}

struct RealDebridMediaInfosResponse: Codable {
    let details: RealDebridMediaDetails
    let modelUrl: String?

    var subtitleLanguages: [String] {
        guard let subs = details.subtitles else { return [] }
        let langs = subs.values
            .compactMap { $0.lang }
            .filter { !$0.isEmpty && $0 != "Unknown" }
        return Array(Set(langs)).sorted()
    }

    // subtitle track keys from the response (e.g. "eng1", "fre1") sorted by key
    var subtitleTrackKeys: [String] {
        details.subtitles?.keys.sorted() ?? []
    }
}

struct RealDebridTranscodeResponse: Codable {
    struct AppleStreams: Codable {
        let full: String
    }
    let apple: AppleStreams
}

// Add this extension to define the stricter character set
extension CharacterSet {
    static let urlQueryValueAllowed: CharacterSet = {
        let generalDelimitersToEncode = ":#[]@"
        let subDelimitersToEncode = "!$&'()*+,;="
        
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "\(generalDelimitersToEncode)\(subDelimitersToEncode)")
        return allowed
    }()
}

struct ImagesResponse: Codable {
    let logos: [Logo]
}

struct Logo: Codable {
    let aspectRatio: Double
    let filePath: String
    let language: String?

    enum CodingKeys: String, CodingKey {
        case aspectRatio = "aspect_ratio"
        case filePath = "file_path"
        case language = "iso_639_1"
    }
}

struct VideoResolveResponse: Codable {
    let directURL: URL
}

struct WatchProviderResponse: Codable {
    let id: Int
    let results: [String: WatchProviderCountryResult]
}

struct WatchProviderCountryResult: Codable {
    let link: String?
    let flatrate: [WatchProviderDetail]?
    let rent: [WatchProviderDetail]?
    let buy: [WatchProviderDetail]?
}

struct WatchProviderDetail: Codable, Identifiable, Hashable {
    let logoPath: String?
    let providerId: Int
    let providerName: String
    let displayPriority: Int?

    var id: Int { providerId }

    enum CodingKeys: String, CodingKey {
        case logoPath = "logo_path"
        case providerId = "provider_id" // Explicitly map provider_id
        case providerName = "provider_name"
        case displayPriority = "display_priority"
    }
}

/// Saved with Home's snapshot: the kind, then the film or show as TMDB gave it.
extension MediaItem: Codable {
    private enum Keys: String, CodingKey { case kind, movie, show }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if try c.decode(String.self, forKey: .kind) == "tv" { self = .tvShow(try c.decode(TVShow.self, forKey: .show)) }
        else { self = .movie(try c.decode(Movie.self, forKey: .movie)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .movie(let m): try c.encode("movie", forKey: .kind); try c.encode(m, forKey: .movie)
        case .tvShow(let s): try c.encode("tv", forKey: .kind); try c.encode(s, forKey: .show)
        }
    }
}
