import SwiftUI

/// A show: the whole series, or one season.
struct ShowView: View {
    let item: MediaItem
    @State private var seasons: [SeasonSummary] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                header
                NavigationLink(value: WatchRoute.sources(SourcePick(item: item, wholeSeries: true))) {
                    Label("Whole series", systemImage: "square.stack.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.wine)

                ForEach(seasons.filter { $0.seasonNumber > 0 }) { s in
                    NavigationLink(value: WatchRoute.sources(SourcePick(item: item, season: s.seasonNumber))) {
                        HStack(spacing: 8) {
                            Text("\(s.seasonNumber)")
                                .font(.system(size: 17, weight: .heavy)).monospacedDigit()
                                .frame(width: 34, height: 34)
                                .background(Theme.grape.opacity(0.28), in: RoundedRectangle(cornerRadius: 9))
                            Text("Season").font(.system(size: 15, weight: .medium))
                            Spacer()
                            if let n = s.episodeCount { FormatBadge(text: "\(n)") }
                        }
                        .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(.horizontal, 4)
        }
        .background(Theme.page)
        .navigationTitle(item.title)
        .task {
            guard seasons.isEmpty, let d = try? await APIService.shared.fetchTVShowDetails(id: item.id) else { return }
            withAnimation(Theme.enter) { seasons = d.seasons }
        }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: tmdbURL(item.underlyingMedia.backdropPath ?? item.underlyingMedia.posterPath, "w780")) { img in
                img.resizable().scaledToFill()
            } placeholder: { Theme.tile }
            .frame(height: 86).clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            HStack(spacing: 4) {
                if !item.year.isEmpty { FormatBadge(text: item.year, solid: true) }
            }
            .padding(8)
        }
        .frame(height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
