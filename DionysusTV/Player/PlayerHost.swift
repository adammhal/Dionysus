import SwiftUI

/// What to play: a title and, for a show, the episode. Resume position comes from watch state.
struct PlayRequest: Identifiable, Hashable {
    var id: String { "\(item.key)-\(season ?? 0)-\(episode ?? 0)" }
    let item: MediaItem
    let season: Int?
    let episode: Int?
}

/// The player's entry point. Until the real player lands (spec v1.5), it opens the episode's sources.
struct PlayerHost: View {
    let request: PlayRequest
    @EnvironmentObject private var router: TVRouter
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Color.black.ignoresSafeArea().task {
            dismiss()
            router.openSources = SourcesRequest(item: request.item, season: request.season, episode: request.episode)
        }
    }
}
