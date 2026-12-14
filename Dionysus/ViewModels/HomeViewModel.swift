import SwiftUI
import UIKit
import AVKit

@MainActor
class HomeViewModel: ObservableObject {
    @Published var trendingMovies: [MediaItem] = []
    @Published var popularMovies: [MediaItem] = []
    @Published var trendingShows: [MediaItem] = []
    @Published var popularShows: [MediaItem] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    func loadAllContent() async {
        isLoading = true
        errorMessage = nil
        do {
            async let trendingMoviesFetch = APIService.shared.fetchMovies(from: "/trending/movie/week")
            async let popularMoviesFetch = APIService.shared.fetchMovies(from: "/movie/popular")
            async let trendingShowsFetch = APIService.shared.fetchTVShows(from: "/trending/tv/week")
            async let popularShowsFetch = APIService.shared.fetchTVShows(from: "/tv/popular")

            let (trMovies, popMovies, trShows, popShows) = try await (trendingMoviesFetch, popularMoviesFetch, trendingShowsFetch, popularShowsFetch)
            self.trendingMovies = trMovies.map(MediaItem.movie)
            self.popularMovies = popMovies.map(MediaItem.movie)
            self.trendingShows = trShows.map(MediaItem.tvShow)
            self.popularShows = popShows.map(MediaItem.tvShow)
            HapticManager.shared.success()
        } catch let apiError as APIError {
            self.errorMessage = apiError.localizedDescription
        } catch {
            self.errorMessage = "Failed to load content: \(error.localizedDescription)"
        }
        isLoading = false
    }
}
