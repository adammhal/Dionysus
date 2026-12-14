import SwiftUI
import UIKit
import AVKit

@MainActor
class TVDetailViewModel: ObservableObject {
    @Published var showDetails: TVShowDetails?
    @Published var selectedSeasonDetails: SeasonDetails?
    @Published var isLoadingDetails = false
    @Published var isLoadingSeason = false

    func fetchDetails(for showId: Int) async {
        guard showDetails == nil else { return }
        isLoadingDetails = true
        do {
            showDetails = try await APIService.shared.fetchTVShowDetails(id: showId)
            if let firstSeason = showDetails?.seasons.first(where: { $0.seasonNumber > 0 }) ?? showDetails?.seasons.first {
                await fetchSeason(tvShowId: showId, seasonNumber: firstSeason.seasonNumber)
            }
        } catch {

        }
        isLoadingDetails = false
    }

    func fetchSeason(tvShowId: Int, seasonNumber: Int) async {
        isLoadingSeason = true
        do {
            selectedSeasonDetails = try await APIService.shared.fetchSeasonDetails(tvShowId: tvShowId, seasonNumber: seasonNumber)
        } catch {

        }
        isLoadingSeason = false
    }
}
