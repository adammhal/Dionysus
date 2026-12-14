import SwiftUI
import UIKit
import AVKit

@MainActor
class GenreViewModel: ObservableObject {
    @Published var media: [MediaItem] = []
    @Published var isLoading = true

    func loadMedia(for genreId: Int) async {
        isLoading = true
        do {
            media = try await APIService.shared.fetchDiscoverMedia(genreId: genreId)
        } catch {

        }
        isLoading = false
    }
}
