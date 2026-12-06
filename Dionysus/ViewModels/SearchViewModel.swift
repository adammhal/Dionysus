import SwiftUI
import UIKit
import AVKit

@MainActor
class SearchViewModel: ObservableObject {
    @Published var searchResults: [MediaItem] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var query = ""

    func performSearch() async {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            searchResults = []
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            searchResults = try await APIService.shared.searchAll(query: query)
        } catch let apiError as APIError {
            self.errorMessage = apiError.localizedDescription
        } catch {
            self.errorMessage = "Search failed: \(error.localizedDescription)"
        }
        isLoading = false
    }
}
