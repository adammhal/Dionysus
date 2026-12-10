import SwiftUI

/// A tap on a title: which title, and which spot on screen it came from (so the zoom starts from that spot).
struct Route: Hashable { let item: MediaItem; let source: String }

enum AppTab: Int, CaseIterable, Identifiable {
    case home, library, settings, search
    var id: Int { rawValue }
    var title: String { ["Home", "Library", "Settings", "Search"][rawValue] }
    var icon: String { ["house.fill", "rectangle.stack.fill", "gearshape.fill", "magnifyingglass"][rawValue] }
}

/// Shared state for the shell: the tab, the chrome fold, and the fly into Library.
@MainActor
final class AppState: ObservableObject {
    @Published var tab: AppTab = .home
    @Published var barMinimized = false
    @Published var homeScrolled = false
    @Published var homePath = NavigationPath()
    @Published var searchPath = NavigationPath()
    @Published var libraryPath = NavigationPath()
    /// Last frame (global) of every poster tapped, so a finished Get can fly from it.
    var sourceFrames: [String: CGRect] = [:]
    var lastSource: [String: String] = [:]
    @Published var libraryTabFrame: CGRect = .zero
    /// Where the minimized bar's tab button sits (bottom left) and the search button (bottom right).
    @Published var barLeftFrame: CGRect = .zero
    @Published var barRightFrame: CGRect = .zero
    @Published var flight: Flight?
    @Published var libraryPulse = 0
    /// The title open in the side panel (wide iPad and Mac).
    @Published var side: Route?
    @Published var sideFrame: CGRect?
    /// Sources open as a panel that grows out of the button you pressed.
    struct SourcesRequest: Identifiable { let id = UUID(); let item: MediaItem; let season: Int?; let episode: Int?; let from: CGRect; let onGot: () -> Void; var fromCard = false; var fromWine = false }
    /// Where to watch grows out of its round button the same way.
    struct ProvidersRequest: Identifiable { let id = UUID(); let providers: WatchProviderCountryResult?; let from: CGRect }
    @Published var whereToWatch: ProvidersRequest?
    @Published var sources: SourcesRequest?

    struct Flight: Identifiable, Equatable { let id = UUID(); let image: URL?; let from: CGRect; let to: CGRect }

    /// After a Get: close everything back to Home, then fly the poster into the Library tab.
    func landInLibrary(_ item: MediaItem) {
        // The target is wherever Library can be reached right now: on Search, the button at the bottom right;
        // with the bar minimized by scrolling, its tab button at the bottom left; otherwise the Library tab itself.
        let onSearch = tab == .search
        let to = onSearch ? barRightFrame : barMinimized ? barLeftFrame : libraryTabFrame
        homePath = NavigationPath(); searchPath = NavigationPath()
        if !onSearch && tab != .home { tab = .home }
        let from = sourceFrames[lastSource[item.key] ?? item.key] ?? CGRect(x: 150, y: 300, width: 128, height: 192)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(520))
            flight = Flight(image: tmdbURL(item.posterPath, "w342"), from: from, to: to)
        }
    }
}
