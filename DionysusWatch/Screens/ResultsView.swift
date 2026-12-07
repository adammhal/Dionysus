import SwiftUI

/// More than one title fits: posters to pick from.
struct ResultsView: View {
    @Environment(WatchState.self) private var state
    let query: String

    var body: some View {
        List(state.results[query] ?? [], id: \.key) { item in
            NavigationLink(value: item.isShow ? WatchRoute.show(item) : WatchRoute.sources(SourcePick(item: item))) {
                HStack(spacing: 10) {
                    Poster(path: item.underlyingMedia.posterPath).frame(width: 36, height: 54)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        HStack(spacing: 4) {
                            if !item.year.isEmpty { FormatBadge(text: item.year) }
                            Image(systemName: item.isShow ? "tv" : "film").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink3)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .navigationTitle(query.capitalized)
    }
}

/// A poster with a soft placeholder.
struct Poster: View {
    let path: String?
    var size = "w185"
    var body: some View {
        AsyncImage(url: tmdbURL(path, size)) { img in
            img.resizable().scaledToFill()
        } placeholder: {
            Theme.tile.overlay(GrapeMark(color: Theme.ink.opacity(0.12)).padding(8))
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
