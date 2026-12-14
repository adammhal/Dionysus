import Foundation
import SwiftUI
import UIKit

enum APIError: LocalizedError {
    case unauthorized(service: String)
    case forbidden(service: String)
    case notFound(endpoint: String)
    case serverError(service: String, statusCode: Int)
    case networkUnavailable
    case decodingFailed(type: String)
    case invalidResponse(service: String)
    case rateLimited(service: String)
    case unknown(statusCode: Int, body: String?)
    case torrentFailed(status: String)
    case infringingFile
    case realDebridCode(code: Int, raw: String)

    var errorDescription: String? {
        switch self {
        case .unauthorized(let service):
            return "\(service) API key is invalid or expired. Update it in Settings."
        case .forbidden(let service):
            return "Access denied by \(service). Check your account or API key."
        case .notFound(let endpoint):
            return "The requested resource was not found: \(endpoint)"
        case .serverError(let service, let statusCode):
            return "\(service) server error (HTTP \(statusCode)). Try again later."
        case .networkUnavailable:
            return "Network connection unavailable. Check your internet connection."
        case .decodingFailed(let type):
            return "Failed to parse \(type) response from server."
        case .invalidResponse(let service):
            return "Received an invalid response from \(service)."
        case .rateLimited(let service):
            return "Too many requests to \(service). Wait a moment and try again."
        case .unknown(let statusCode, let body):
            var message = "Request failed with HTTP \(statusCode)."
            if let body = body, !body.isEmpty {
                message += " Response: \(body)"
            }
            return message
        case .torrentFailed(let status):
            let reason: String
            switch status {
            case "error": reason = "encountered an error"
            case "dead": reason = "is no longer available"
            case "virus": reason = "was flagged as malware"
            case "magnet_error": reason = "has an invalid magnet link"
            default: reason = "failed (status: \(status))"
            }
            return "Torrent \(reason) on Real-Debrid."
        case .infringingFile:
            return "Real-Debrid has blocked this torrent due to a copyright claim. Try a different source."
        case .realDebridCode(let code, let raw):
            let p = APIError.realDebrid(code: code, raw: raw)
            return "\(p.title). \(p.detail)"
        }
    }

    static func from(httpResponse: HTTPURLResponse, data: Data, service: String) -> APIError {
        let body = String(data: data, encoding: .utf8)
        // Real-Debrid sends {"error": "too_many_active_downloads", "error_code": 21}. Use the code; it says why.
        if service == "Real-Debrid",
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let code = json["error_code"] as? Int {
            if code == 8 { return .unauthorized(service: service) }
            return .realDebridCode(code: code, raw: json["error"] as? String ?? "")
        }
        switch httpResponse.statusCode {
        case 401:
            return .unauthorized(service: service)
        case 403:
            return .forbidden(service: service)
        case 404:
            return .notFound(endpoint: httpResponse.url?.path ?? "unknown")
        case 429:
            return .rateLimited(service: service)
        case 451:
            return .infringingFile
        case 500...599:
            return .serverError(service: service, statusCode: httpResponse.statusCode)
        default:
            return .unknown(statusCode: httpResponse.statusCode, body: body)
        }
    }
}

class APIService {
    static let shared = APIService()
    private init() {}

    private let baseUrl = "https://api.themoviedb.org/3"
    private let dionysusServerBaseURL = "https://dionysus-server-py-production.up.railway.app"

    private func fetch<T: Codable>(from url: URL, service: String = "TMDB") async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(from: url)
        } catch let urlError as URLError where urlError.code == .notConnectedToInternet || urlError.code == .networkConnectionLost {
            throw APIError.networkUnavailable
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse(service: service)
        }
        guard httpResponse.statusCode == 200 else {
            let error = APIError.from(httpResponse: httpResponse, data: data, service: service)
            print("[API] \(service) request failed: \(error.localizedDescription)")
            throw error
        }
        let decoder = JSONDecoder()
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            print("[API] Decoding error for \(T.self) from \(url): \(error)")
            throw APIError.decodingFailed(type: String(describing: T.self))
        }
    }


    func fetchMovies(from endpoint: String) async throws -> [Movie] {
        let url = URL(string: "\(baseUrl)\(endpoint)?api_key=\(SettingsManager.shared.tmdbApiKey)")!
        let response: MovieResponse = try await fetch(from: url)
        return response.results
    }

    func fetchTVShows(from endpoint: String) async throws -> [TVShow] {
        let url = URL(string: "\(baseUrl)\(endpoint)?api_key=\(SettingsManager.shared.tmdbApiKey)")!
        let response: TVShowResponse = try await fetch(from: url)
        return response.results
    }

    func searchAll(query: String) async throws -> [MediaItem] {
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let movieUrl = URL(string: "\(baseUrl)/search/movie?api_key=\(SettingsManager.shared.tmdbApiKey)&query=\(encodedQuery)")!
        let tvShowUrl = URL(string: "\(baseUrl)/search/tv?api_key=\(SettingsManager.shared.tmdbApiKey)&query=\(encodedQuery)")!

        async let movies: MovieResponse = fetch(from: movieUrl)
        async let tvShows: TVShowResponse = fetch(from: tvShowUrl)

        let fetchedMovies = (try? await movies)?.results ?? []
        let fetchedTVShows = (try? await tvShows)?.results ?? []

        return (fetchedMovies.map(MediaItem.movie) + fetchedTVShows.map(MediaItem.tvShow))
            .sorted { $0.underlyingMedia.voteAverage > $1.underlyingMedia.voteAverage }
    }

    func fetchVideos(for media: any Media) async throws -> [Video] {
        let endpoint = media is Movie ? "/movie/\(media.id)/videos" : "/tv/\(media.id)/videos"
        let url = URL(string: "\(baseUrl)\(endpoint)?api_key=\(SettingsManager.shared.tmdbApiKey)")!
        let response: VideoResponse = try await fetch(from: url)
        return response.results.filter { $0.site == "YouTube" }
    }

    func fetchImdbId(for media: any Media) async -> String? {
        let endpoint = media is Movie ? "/movie/\(media.id)/external_ids" : "/tv/\(media.id)/external_ids"
        let url = URL(string: "\(baseUrl)\(endpoint)?api_key=\(SettingsManager.shared.tmdbApiKey)")!
        return (try? await fetch(from: url) as ExternalIds)?.imdbId
    }

    /// One search for everyone who asks within a minute: the title page's release check and its Sources meter
    /// asked the server the same thing at the same moment.
    func searchTorrents(query: String, imdbId: String? = nil, tmdbId: Int? = nil, forceRefresh: Bool = false) async throws -> [Torrent] {
        let k = "\(query)|" + (imdbId ?? "tmdb\(tmdbId ?? 0)")
        if forceRefresh { await TorrentSearches.shared.drop(k) }
        return try await TorrentSearches.shared.run(k) { try await self.searchTorrentsOnce(query: query, imdbId: imdbId, tmdbId: tmdbId, forceRefresh: forceRefresh) }
    }

    private func searchTorrentsOnce(query: String, imdbId: String?, tmdbId: Int?, forceRefresh: Bool) async throws -> [Torrent] {
        let torrentApiUrl = "https://dionysus-server-py-production.up.railway.app"
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""

        var urlString = "\(torrentApiUrl)/api/v1/all/search?query=\(encodedQuery)"
        if let imdbId {
            urlString += "&imdb_id=\(imdbId)"
        } else if let tmdbId {
            urlString += "&tmdb_id=\(tmdbId)"
        }
        if forceRefresh {
            urlString += "&force_refresh=true"
        }

        print("[API] Searching torrents: \(urlString)")
        let url = URL(string: urlString)!

        var request = URLRequest(url: url)
        // Send the user's RD token so the backend can tag results as cached.
        let rdToken = SettingsManager.shared.realDebridApiKey
        if !rdToken.isEmpty {
            request.setValue(rdToken, forHTTPHeaderField: "X-RD-Token")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let urlError as URLError where urlError.code == .notConnectedToInternet || urlError.code == .networkConnectionLost {
            throw APIError.networkUnavailable
        }

        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            if let httpResponse = response as? HTTPURLResponse {
                let error = APIError.from(httpResponse: httpResponse, data: data, service: "Dionysus Search")
                print("[API] Torrent search failed: \(error.localizedDescription)")
                throw error
            }
            throw APIError.invalidResponse(service: "Dionysus Search")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            let torrentResponse = try decoder.decode(TorrentResponse.self, from: data)
            // never a theatre copy, even from a cached server answer (spec v1.6)
            return torrentResponse.data.filter { !Theatrical.matches($0.name) }
        } catch {
            print("[API] Decoding error for torrent search: \(error)")
            throw APIError.decodingFailed(type: "TorrentResponse")
        }
    }

    func fetchUserTorrentHashes() async throws -> Set<String> {
        let url = URL(string: "https://api.real-debrid.com/rest/1.0/torrents")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(SettingsManager.shared.realDebridApiKey)", forHTTPHeaderField: "Authorization")
        
        print("[API] Fetching user torrents from: \(url)")
        
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let urlError as URLError where urlError.code == .notConnectedToInternet || urlError.code == .networkConnectionLost {
            throw APIError.networkUnavailable
        }
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            if let httpResponse = response as? HTTPURLResponse {
                let error = APIError.from(httpResponse: httpResponse, data: data, service: "Real-Debrid")
                print("[API] Fetch user torrents failed: \(error.localizedDescription)")
                throw error
            }
            throw APIError.invalidResponse(service: "Real-Debrid")
        }
        let userTorrents = try JSONDecoder().decode([RealDebridTorrent].self, from: data)
        return Set(userTorrents.map { $0.hash.lowercased() })
    }

    func fetchTVShowDetails(id: Int) async throws -> TVShowDetails {
        let url = URL(string: "\(baseUrl)/tv/\(id)?api_key=\(SettingsManager.shared.tmdbApiKey)")!
        return try await fetch(from: url)
    }

    func fetchSeasonDetails(tvShowId: Int, seasonNumber: Int) async throws -> SeasonDetails {
        let url = URL(string: "\(baseUrl)/tv/\(tvShowId)/season/\(seasonNumber)?api_key=\(SettingsManager.shared.tmdbApiKey)")!
        return try await fetch(from: url)
    }

    func fetchDiscoverMedia(genreId: Int) async throws -> [MediaItem] {
        let movieUrl = URL(string: "\(baseUrl)/discover/movie?api_key=\(SettingsManager.shared.tmdbApiKey)&with_genres=\(genreId)")!
        let tvUrl = URL(string: "\(baseUrl)/discover/tv?api_key=\(SettingsManager.shared.tmdbApiKey)&with_genres=\(genreId)")!

        async let movies: MovieResponse = fetch(from: movieUrl)
        async let tvShows: TVShowResponse = fetch(from: tvUrl)

        let fetchedMovies = (try? await movies)?.results ?? []
        let fetchedTVShows = (try? await tvShows)?.results ?? []

        return (fetchedMovies.map(MediaItem.movie) + fetchedTVShows.map(MediaItem.tvShow))
            .sorted { $0.underlyingMedia.voteAverage > $1.underlyingMedia.voteAverage }
    }

    func addAndSelectTorrent(magnet: String) async throws {
        print("[API] Starting Add & Select Torrent flow...")
        let addedTorrent = try await addMagnetToRealDebrid(magnet: magnet)
        print("[API] Magnet added successfully. Torrent ID: \(addedTorrent.id). Now selecting files...")
        try await selectTorrentFiles(torrentId: addedTorrent.id)
        print("[API] Files selected successfully.")
    }

    func addMagnetForInspection(magnet: String) async throws -> (torrentId: String, info: RealDebridTorrentInfo) {
        let added = try await addMagnetToRealDebrid(magnet: magnet)
        let info = try await waitForFileSelection(id: added.id)
        return (added.id, info)
    }

    func addDummyAndDelete() async {
        // Syntactically valid but unresolvable hash — RD still creates the entry (201),
        // changing the library state so Infuse detects a diff on its next scan.
        let dummy = "magnet:?xt=urn:btih:0000000000000000000000000000000000000000&dn=dummy"
        do {
            let added = try await addMagnetToRealDebrid(magnet: dummy)
            // Give Infuse enough time to pick up the change on its next poll
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            try? await deleteTorrent(id: added.id)
        } catch {
            // Best-effort — silently ignore failures
        }
    }

    func confirmTorrentSelection(id: String) async throws {
        try await selectTorrentFiles(torrentId: id)
    }

    private func addMagnetToRealDebrid(magnet: String) async throws -> RealDebridAddTorrentResponse {
        let url = URL(string: "https://api.real-debrid.com/rest/1.0/torrents/addMagnet")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(SettingsManager.shared.realDebridApiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        
        // Use custom .urlQueryValueAllowed to ensure '&' and '=' inside the magnet are encoded.
        let safeMagnet = magnet.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? ""
        request.httpBody = "magnet=\(safeMagnet)".data(using: .utf8)

        print("[RD-API] Adding Magnet...")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse(service: "Real-Debrid")
        }
        print("[RD-API] Add Magnet Response Code: \(httpResponse.statusCode)")
        if httpResponse.statusCode != 201 {
            let error = APIError.from(httpResponse: httpResponse, data: data, service: "Real-Debrid")
            print("[RD-API] Add Magnet error: \(error.localizedDescription)")
            throw error
        }
        
        return try JSONDecoder().decode(RealDebridAddTorrentResponse.self, from: data)
    }

    private func selectTorrentFiles(torrentId: String) async throws {
        let url = URL(string: "https://api.real-debrid.com/rest/1.0/torrents/selectFiles/\(torrentId)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(SettingsManager.shared.realDebridApiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = "files=all".data(using: .utf8)

        print("[RD-API] Selecting all files for torrent: \(torrentId)")

        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse(service: "Real-Debrid")
        }
        print("[RD-API] Select Files Response Code: \(httpResponse.statusCode)")
        if httpResponse.statusCode != 204 {
            let error = APIError.from(httpResponse: httpResponse, data: data, service: "Real-Debrid")
            print("[RD-API] Select Files error: \(error.localizedDescription)")
            throw error
        }
    }

    private func waitForFileSelection(id: String) async throws -> RealDebridTorrentInfo {
        for _ in 0..<15 {
            let info = try await fetchTorrentInfo(id: id)
            if ["error", "dead", "virus", "magnet_error"].contains(info.status) {
                throw APIError.torrentFailed(status: info.status)
            }
            if info.status != "magnet_conversion" {
                return info
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        throw APIError.serverError(service: "Real-Debrid", statusCode: 408)
    }

    func pollUntilDownloaded(id: String) async throws -> RealDebridTorrentInfo {
        let terminalErrors: Set<String> = ["error", "dead", "virus", "magnet_error"]
        for _ in 0..<30 {
            let info = try await fetchTorrentInfo(id: id)
            if info.status == "downloaded" { return info }
            if terminalErrors.contains(info.status) {
                throw APIError.torrentFailed(status: info.status)
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        throw APIError.serverError(service: "Real-Debrid", statusCode: 408)
    }

    func unrestrict(link: String) async throws -> RealDebridUnrestrictResponse {
        let url = URL(string: "https://api.real-debrid.com/rest/1.0/unrestrict/link")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(SettingsManager.shared.realDebridApiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safeLink = link.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? ""
        request.httpBody = "link=\(safeLink)".data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse(service: "Real-Debrid")
        }
        if httpResponse.statusCode != 200 {
            throw APIError.from(httpResponse: httpResponse, data: data, service: "Real-Debrid")
        }
        print("[Unrestrict] Raw JSON: \(String(data: data, encoding: .utf8) ?? "<binary>")")
        return try JSONDecoder().decode(RealDebridUnrestrictResponse.self, from: data)
    }

    func fetchStreamURL(id: String) async throws -> URL {
        let url = URL(string: "https://api.real-debrid.com/rest/1.0/streaming/transcode/\(id)")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(SettingsManager.shared.realDebridApiKey)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        print("[Transcode] Status: \(statusCode), body: \(String(data: data, encoding: .utf8) ?? "<binary>")")
        guard statusCode == 200 else {
            throw APIError.invalidResponse(service: "Real-Debrid")
        }
        let result = try JSONDecoder().decode(RealDebridTranscodeResponse.self, from: data)
        guard let streamURL = URL(string: result.apple.full) else {
            throw APIError.decodingFailed(type: "RealDebridTranscodeResponse")
        }
        return streamURL
    }

    func fetchMediaInfos(id: String) async throws -> RealDebridMediaInfosResponse {
        let url = URL(string: "https://api.real-debrid.com/rest/1.0/streaming/mediaInfos/\(id)")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(SettingsManager.shared.realDebridApiKey)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        print("[MediaInfos] Status: \(statusCode), body: \(String(data: data, encoding: .utf8) ?? "<binary>")")
        guard statusCode == 200 else {
            throw APIError.invalidResponse(service: "Real-Debrid")
        }
        return try JSONDecoder().decode(RealDebridMediaInfosResponse.self, from: data)
    }

    func fetchMovie(id: Int) async throws -> Movie {
        let url = URL(string: "\(baseUrl)/movie/\(id)?api_key=\(SettingsManager.shared.tmdbApiKey)")!
        return try await fetch(from: url)
    }

    func fetchTVShow(id: Int) async throws -> TVShow {
        let url = URL(string: "\(baseUrl)/tv/\(id)?api_key=\(SettingsManager.shared.tmdbApiKey)")!
        return try await fetch(from: url)
    }

    func fetchImages(for media: any Media) async throws -> ImagesResponse {
        let endpoint = media is Movie ? "/movie/\(media.id)/images" : "/tv/\(media.id)/images"
        let url = URL(string: "\(baseUrl)\(endpoint)?api_key=\(SettingsManager.shared.tmdbApiKey)")!
        return try await fetch(from: url)
    }

    func getBrandedImageURL(for media: any Media) -> URL? {
        guard let backdropPath = media.backdropPath else { return nil }

        let mediaType = media is Movie ? "movie" : "tv"
        let urlString = "\(dionysusServerBaseURL)/api/v1/image/branded?backdrop_path=\(backdropPath)&media_type=\(mediaType)&media_id=\(media.id)"

        return URL(string: urlString)
    }

    func resolveYoutubeURL(for videoKey: String) async throws -> URL? {
        let urlString = "\(dionysusServerBaseURL)/api/v1/resolve_video?video_key=\(videoKey)"
        guard let url = URL(string: urlString) else { return nil }

        let response: VideoResolveResponse = try await fetch(from: url)
        return response.directURL
    }

    func fetchTorrentInfo(id: String) async throws -> RealDebridTorrentInfo {
        let url = URL(string: "https://api.real-debrid.com/rest/1.0/torrents/info/\(id)")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(SettingsManager.shared.realDebridApiKey)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse(service: "Real-Debrid")
        }

        if httpResponse.statusCode == 200 {
            return try JSONDecoder().decode(RealDebridTorrentInfo.self, from: data)
        }

        throw APIError.from(httpResponse: httpResponse, data: data, service: "Real-Debrid")
    }

    func fetchTorrents(page: Int) async throws -> [RealDebridTorrent] {
        let url = URL(string: "https://api.real-debrid.com/rest/1.0/torrents?page=\(page)&limit=50")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(SettingsManager.shared.realDebridApiKey)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse(service: "Real-Debrid")
        }

        if httpResponse.statusCode == 200 {
            return try JSONDecoder().decode([RealDebridTorrent].self, from: data)
        }

        if httpResponse.statusCode == 204 {
            return []
        }

        throw APIError.from(httpResponse: httpResponse, data: data, service: "Real-Debrid")
    }

    func deleteTorrent(id: String) async throws {
        let url = URL(string: "https://api.real-debrid.com/rest/1.0/torrents/delete/\(id)")!
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(SettingsManager.shared.realDebridApiKey)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse(service: "Real-Debrid")
        }

        if httpResponse.statusCode != 204 {
            throw APIError.from(httpResponse: httpResponse, data: data, service: "Real-Debrid")
        }
    }

    func pingServer() async {
        guard let url = URL(string: "\(dionysusServerBaseURL)/health") else { return }
        let request = URLRequest(url: url, timeoutInterval: 30)
        _ = try? await URLSession.shared.data(for: request)
        print("🏓 [API] Server ping complete")
    }

    func fetchWatchProviders(for media: any Media) async throws -> WatchProviderCountryResult? {
        let mediaType = media is Movie ? "movie" : "tv"
        let url = URL(string: "\(baseUrl)/\(mediaType)/\(media.id)/watch/providers?api_key=\(SettingsManager.shared.tmdbApiKey)")!

        let response: WatchProviderResponse = try await fetch(from: url)

        let currentRegion = Locale.current.region?.identifier ?? "US"

        return response.results[currentRegion]
    }
}

// MARK: - Home rows (spec v1.6)

struct TMDBCollectionHit: Codable, Identifiable, Sendable {
    let id: Int
    let name: String
    let poster_path: String?
    let backdrop_path: String?
}

struct TMDBCollectionResponse: Codable {
    let results: [TMDBCollectionHit]
}

struct TMDBCollectionDetail: Codable {
    let id: Int
    let name: String
    let poster_path: String?
    let backdrop_path: String?
    let parts: [Movie]
}

struct TMDBAiredEpisode: Codable {
    let season_number: Int
    let episode_number: Int
    let air_date: String?
    let name: String?
}

struct TMDBShowAiring: Codable {
    let last_episode_to_air: TMDBAiredEpisode?
}

extension APIService {
    /// A TMDB URL with the key, and an optional query already written as `a=b&c=d`.
    private func tmdbRequestURL(_ path: String, _ query: String = "") -> URL {
        let extra = query.isEmpty ? "" : "&\(query)"
        return URL(string: "\(baseUrl)\(path)?api_key=\(SettingsManager.shared.tmdbApiKey)\(extra)")!
    }

    func discoverMovies(_ query: String) async throws -> [Movie] {
        let response: MovieResponse = try await fetch(from: tmdbRequestURL("/discover/movie", query))
        return response.results
    }

    func discoverShows(_ query: String) async throws -> [TVShow] {
        let response: TVShowResponse = try await fetch(from: tmdbRequestURL("/discover/tv", query))
        return response.results
    }

    func recommendations(movieID: Int) async throws -> [Movie] {
        let response: MovieResponse = try await fetch(from: tmdbRequestURL("/movie/\(movieID)/recommendations"))
        return response.results
    }

    func searchCollections(_ name: String) async throws -> [TMDBCollectionHit] {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
        let response: TMDBCollectionResponse = try await fetch(from: tmdbRequestURL("/search/collection", "query=\(encoded)"))
        return response.results
    }

    func fetchCollection(id: Int) async throws -> TMDBCollectionDetail {
        try await fetch(from: tmdbRequestURL("/collection/\(id)"))
    }

    /// The show's last aired episode, for New Episodes.
    func fetchShowAiring(id: Int) async throws -> TMDBShowAiring {
        try await fetch(from: tmdbRequestURL("/tv/\(id)"))
    }
}


/// Torrent searches in flight and from the last minute, shared by key.
actor TorrentSearches {
    static let shared = TorrentSearches()
    private var tasks: [String: (Task<[Torrent], Error>, Date)] = [:]
    func run(_ k: String, _ work: @escaping @Sendable () async throws -> [Torrent]) async throws -> [Torrent] {
        if let (t, at) = tasks[k], Date().timeIntervalSince(at) < 60 { return try await t.value }
        let t = Task { try await work() }
        tasks[k] = (t, Date())
        do { return try await t.value } catch { tasks[k] = nil; throw error }
    }
    func drop(_ k: String) { tasks[k] = nil }
}
