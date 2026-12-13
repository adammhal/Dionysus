import Foundation
import SwiftUI
import CryptoKit

class TraktService: ObservableObject {
    static let shared = TraktService()

    @Published var isAuthenticated = false
    @Published var isAuthenticating = false
    @Published var watchedMovieIDs = Set<Int>()
    @Published var watchedShowIDs = Set<Int>()
    @Published var watchedEpisodeIDs = Set<String>()
    @Published var watchedEpisodeCounts = [Int: Int]()

    private(set) var accessToken: String? {
        didSet {
            DispatchQueue.main.async {
                self.isAuthenticated = self.accessToken != nil
                if self.isAuthenticated {
                    self.fetchWatchedMovies()
                    self.fetchWatchedShows()
                }
            }
        }
    }
    private var refreshToken: String?

    private init() {
        self.accessToken = KeychainHelper.shared.read(for: "trakt_access_token")
        self.refreshToken = KeychainHelper.shared.read(for: "trakt_refresh_token")
        
        checkAndRefreshToken()
    }

    // PKCE (Trakt issues no client secret for this app). One verifier per sign-in attempt.
    private var pkceVerifier: String?
    private func newVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    private func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// Starts a sign-in: a fresh verifier, and the authorize URL carrying its challenge.
    func makeAuthorizationURL() -> URL {
        let verifier = newVerifier()
        pkceVerifier = verifier
        UserDefaults.standard.set(verifier, forKey: "trakt.pkceVerifier")
        var components = URLComponents(string: "https://trakt.tv/oauth/authorize")!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: Secrets.traktClientID),
            URLQueryItem(name: "redirect_uri", value: Secrets.traktCallbackURL),
            URLQueryItem(name: "code_challenge", value: challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        return components.url!
    }
    var authorizationURL: URL { makeAuthorizationURL() }

    func handle(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let code = components.queryItems?.first(where: { $0.name == "code" })?.value else {
            return
        }
        exchangeCodeForToken(code: code)
    }

    private func exchangeCodeForToken(code: String) {
        isAuthenticating = true
        let url = URL(string: "https://api.trakt.tv/oauth/token")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2", forHTTPHeaderField: "trakt-api-version")
        request.setValue(Secrets.traktClientID, forHTTPHeaderField: "trakt-api-key")
        let body: [String: Any] = [
            "code": code,
            "client_id": Secrets.traktClientID,
            "code_verifier": pkceVerifier ?? UserDefaults.standard.string(forKey: "trakt.pkceVerifier") ?? "",
            "redirect_uri": Secrets.traktCallbackURL,
            "grant_type": "authorization_code"
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: request) { data, response, error in
            DispatchQueue.main.async {
                self.isAuthenticating = false
            }
            guard let data = data,
                  let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                return
            }
            
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let accessToken = json["access_token"] as? String,
                  let refreshToken = json["refresh_token"] as? String else {
                return
            }
            self.saveTokens(accessToken: accessToken, refreshToken: refreshToken)
            DispatchQueue.main.async { self.pkceVerifier = nil; UserDefaults.standard.removeObject(forKey: "trakt.pkceVerifier") }
        }.resume()
    }
    
    func checkAndRefreshToken() {
        guard let currentRefreshToken = self.refreshToken else {
            DispatchQueue.main.async {
                self.isAuthenticated = false
            }
            return
        }
        
        isAuthenticating = true
        let url = URL(string: "https://api.trakt.tv/oauth/token")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2", forHTTPHeaderField: "trakt-api-version")
        request.setValue(Secrets.traktClientID, forHTTPHeaderField: "trakt-api-key")
        let body: [String: Any] = [
            "refresh_token": currentRefreshToken,
            "client_id": Secrets.traktClientID,
            "redirect_uri": Secrets.traktCallbackURL,
            "grant_type": "refresh_token"
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        
        URLSession.shared.dataTask(with: request) { data, response, error in
            DispatchQueue.main.async {
                self.isAuthenticating = false
            }
            
            guard let data = data,
                  let httpResponse = response as? HTTPURLResponse else {
                return
            }
            
            guard httpResponse.statusCode == 200 else {
                DispatchQueue.main.async {
                    self.signOut()
                }
                return
            }
            
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let newAccessToken = json["access_token"] as? String,
                  let newRefreshToken = json["refresh_token"] as? String else {
                return
            }
            
            self.saveTokens(accessToken: newAccessToken, refreshToken: newRefreshToken)
            
        }.resume()
    }

    func signOut() {
        KeychainHelper.shared.delete(for: "trakt_access_token")
        KeychainHelper.shared.delete(for: "trakt_refresh_token")
        self.accessToken = nil
        self.refreshToken = nil
        DispatchQueue.main.async {
            self.watchedMovieIDs = Set<Int>()
            self.watchedShowIDs = Set<Int>()
            self.watchedEpisodeIDs = Set<String>()
            self.watchedEpisodeCounts = [Int: Int]()
        }
    }

    private func saveTokens(accessToken: String, refreshToken: String) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        KeychainHelper.shared.save(token: accessToken, for: "trakt_access_token")
        KeychainHelper.shared.save(token: refreshToken, for: "trakt_refresh_token")
    }

    func fetchWatchedMovies() {
        guard let accessToken = accessToken else { return }
        let url = URL(string: "https://api.trakt.tv/sync/watched/movies")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("2", forHTTPHeaderField: "trakt-api-version")
        request.setValue(Secrets.traktClientID, forHTTPHeaderField: "trakt-api-key")

        URLSession.shared.dataTask(with: request) { data, _, _ in
            guard let data = data,
                  let watchedMovies = try? JSONDecoder().decode([TraktWatchedMovie].self, from: data) else {
                return
            }
            let movieIDs = watchedMovies.compactMap { $0.movie.ids.tmdb }
            DispatchQueue.main.async {
                self.watchedMovieIDs = Set(movieIDs)
            }
        }.resume()
    }

    func fetchWatchedShows() {
        guard let accessToken = accessToken else { return }
        let url = URL(string: "https://api.trakt.tv/sync/watched/shows")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("2", forHTTPHeaderField: "trakt-api-version")
        request.setValue(Secrets.traktClientID, forHTTPHeaderField: "trakt-api-key")

        URLSession.shared.dataTask(with: request) { data, _, _ in
            guard let data = data,
                  let watchedShows = try? JSONDecoder().decode([TraktWatchedShow].self, from: data) else {
                return
            }
            let showIDs = watchedShows.compactMap { $0.show.ids.tmdb }
            var episodeIDs = Set<String>()
            var episodeCounts = [Int: Int]()
            
            for show in watchedShows {
                guard let showID = show.show.ids.tmdb else { continue }
                var countForShow = 0
                for season in show.seasons {
                    for episode in season.episodes {
                        episodeIDs.insert("\(showID)-\(season.number)-\(episode.number)")
                        countForShow += 1
                    }
                }
                episodeCounts[showID] = countForShow
            }
            
            DispatchQueue.main.async {
                self.watchedShowIDs = Set(showIDs)
                self.watchedEpisodeIDs = episodeIDs
                self.watchedEpisodeCounts = episodeCounts
            }
        }.resume()
    }
}


// MARK: - Recent history (Home rows: Continue Watching fallback, New Episodes, Because You Watched, Watch Again)

struct TraktHistoryIDs: Decodable { let tmdb: Int? }
struct TraktHistoryMedia: Decodable { let title: String?; let ids: TraktHistoryIDs }
struct TraktHistoryEpisode: Decodable { let season: Int; let number: Int }
struct TraktHistoryEntry: Decodable {
    let watched_at: String
    let movie: TraktHistoryMedia?
    let show: TraktHistoryMedia?
    let episode: TraktHistoryEpisode?
}

extension TraktService {
    /// Recent history, newest first. `kind` is "movies" or "shows" (/sync/history/{kind}).
    func fetchHistory(_ kind: String, limit: Int) async -> [TraktHistoryEntry] {
        guard let token = accessToken, let url = URL(string: "https://api.trakt.tv/sync/history/\(kind)?limit=\(limit)") else { return [] }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("2", forHTTPHeaderField: "trakt-api-version")
        request.setValue(Secrets.traktClientID, forHTTPHeaderField: "trakt-api-key")
        guard let pair = try? await URLSession.shared.data(for: request),
              let http = pair.1 as? HTTPURLResponse, http.statusCode == 200 else { return [] }
        return (try? JSONDecoder().decode([TraktHistoryEntry].self, from: pair.0)) ?? []
    }
}
