import SwiftUI

@MainActor
final class DetailModel: ObservableObject {
    @Published var seasons: [SeasonSummary] = []
    @Published var selectedSeason: Int = 1
    @Published var episodes: [Episode] = []
    @Published var error: Error?

    let item: MediaItem
    init(item: MediaItem) { self.item = item }

    func load() async {
        guard case .tvShow = item else { return }
        do {
            let details = try await APIService.shared.fetchTVShowDetails(id: item.id)
            seasons = details.seasons.filter { $0.seasonNumber > 0 }
            if let first = seasons.first { await select(first.seasonNumber) }
        } catch {
            self.error = error
        }
    }

    func select(_ number: Int) async {
        guard number != selectedSeason || episodes.isEmpty else { return }
        selectedSeason = number
        do {
            let eps = try await APIService.shared.fetchSeasonDetails(tvShowId: item.id, seasonNumber: number).episodes
            withAnimation(TV.spring) { episodes = eps }
            error = nil
        } catch {
            self.error = error
        }
    }
}

/// One title on the set: the art fills the screen, the logo stands in the lamp light,
/// seasons are footlit, and episodes are cards with their own stills.
struct DetailView: View {
    @StateObject private var model: DetailModel
    @EnvironmentObject private var router: TVRouter
    @State private var depth: Double = 0

    init(item: MediaItem) { _model = StateObject(wrappedValue: DetailModel(item: item)) }

    var body: some View {
        ZStack {
            HouseBackdrop(item: model.item, dim: depth)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 50) {
                    header
                    if model.item.isShow {
                        seasonPicker
                        episodeShelf
                    }
                    if let error = model.error { ErrorBanner(error: error) }
                }
                .padding(.bottom, 90)
            }
            .scrollClipDisabled()
            .onScrollGeometryChange(for: Double.self) { min(1, max(0, ($0.contentOffset.y + $0.contentInsets.top) / 600)) } action: { _, v in depth = v }
        }
        .toolbar(.hidden, for: .tabBar)
        .task { await model.load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 22) {
            TitleMark(item: model.item)
            Text(model.item.meta).font(.system(size: 26, weight: .medium)).foregroundStyle(Theme.ink2)
            Text(model.item.underlyingMedia.overview).font(.system(size: 26)).foregroundStyle(Theme.ink2).lineLimit(3)
                .frame(maxWidth: 900, alignment: .leading)
            HStack(spacing: 26) {
                Button {
                    router.openSources = SourcesRequest(item: model.item, season: model.item.isShow ? model.selectedSeason : nil, episode: nil)
                } label: {
                    Label(model.item.isShow ? "Season \(model.selectedSeason)" : "Sources", systemImage: "bolt.fill")
                        .contentTransition(.numericText())
                }
                .buttonStyle(ActionStyle(primary: true))
                if model.item.isShow {
                    Button { router.openSources = SourcesRequest(item: model.item, season: nil, episode: nil) } label: { Text("Whole series") }
                        .buttonStyle(ActionStyle())
                }
            }
            .padding(.top, 8)
        }
        .padding(.leading, TV.margin)
        .frame(height: model.item.isShow ? 700 : 900, alignment: .bottomLeading)
        .focusSection()
    }

    private var seasonPicker: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
                ForEach(model.seasons) { s in
                    SeasonTab(number: s.seasonNumber, selected: s.seasonNumber == model.selectedSeason) {
                        Task { await model.select(s.seasonNumber) }
                    }
                }
            }
            .padding(.horizontal, TV.margin).padding(.vertical, 10)
        }
        .scrollClipDisabled()
        .focusSection()
    }

    private var episodeShelf: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 40) {
                ForEach(model.episodes) { ep in
                    EpisodeCard(episode: ep, fallback: model.item.backdropPath) {
                        router.openSources = SourcesRequest(item: model.item, season: ep.seasonNumber, episode: ep.episodeNumber)
                    }
                }
            }
            .padding(.horizontal, TV.margin).padding(.top, 24).padding(.bottom, 10)
        }
        .scrollClipDisabled()
        .focusSection()
    }
}

/// A season: its number, footlit when it is the one shown; focus lights it.
struct SeasonTab: View {
    let number: Int
    let selected: Bool
    let action: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            VStack(spacing: 12) {
                Text("Season \(number)").font(.system(size: 28, weight: selected ? .bold : .medium))
                    .foregroundStyle(focused ? Color.black : (selected ? Theme.ink : Theme.ink2))
                    .padding(.horizontal, 28).frame(height: 64)
                    .background(Capsule().fill(focused ? Theme.ink : .clear))
                Capsule().fill(Theme.ink).frame(width: 44, height: 3).opacity(selected ? 1 : 0)
            }
            .scaleEffect(focused ? 1.06 : 1)
            .animation(TV.spring, value: focused)
            .animation(TV.spring, value: selected)
        }
        .buttonStyle(.plain)
        .focused($focused)
        // landing on a season shows it, the way the remote is meant to feel
        .onChange(of: focused) { _, f in if f && !selected { action() } }
    }
}

/// An episode: its still, its number and name under it, lit when focused.
struct EpisodeCard: View {
    let episode: Episode
    let fallback: String?
    let action: () -> Void
    @State private var lit = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Button(action: action) {
                Art(url: tmdbURL(episode.stillPath ?? fallback, "w780"))
                    .frame(width: 440, height: 248)
                    .background(Theme.tile)
                    .overlay(alignment: .bottomLeading) {
                        Text("E\(episode.episodeNumber)").font(.system(size: 22, weight: .heavy)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 12).frame(height: 36)
                            .background(.black.opacity(0.55), in: Capsule()).padding(14)
                    }
            }
            .buttonStyle(LitCardStyle(onFocus: { lit = $0 }))
            VStack(alignment: .leading, spacing: 6) {
                Text(episode.name).font(.system(size: 24, weight: .semibold)).foregroundStyle(lit ? Theme.ink : Theme.ink2).lineLimit(1)
                if let overview = episode.overview, !overview.isEmpty {
                    Text(overview).font(.system(size: 20)).foregroundStyle(Theme.ink3).lineLimit(2)
                        .opacity(lit ? 1 : 0)
                }
            }
            .frame(width: 440, alignment: .leading)
            .animation(TV.spring, value: lit)
        }
    }
}
