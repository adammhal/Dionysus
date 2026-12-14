import SwiftUI

/// Genre tiles that zoom into a genre page, and results as you type (the field lives in the tab bar).
struct SearchScreen: View {
    @EnvironmentObject var state: AppState
    @Binding var query: String
    @StateObject private var vm = SearchViewModel()
    @StateObject private var discover = TraktDiscover.shared
    @StateObject private var files = DebridFilesViewModel()
    @State private var scope: Scope = .all
    /// "steel ball run", "the bear s2e4": straight to that season or episode
    @State private var resolved: Resolved?
    @Environment(\.horizontalSizeClass) private var size
    enum Scope: Hashable { case all, library, watchlist }
    private var watchlistHits: [MediaItem] { query.isEmpty ? discover.watchlist : discover.watchlist.filter { $0.title.localizedCaseInsensitiveContains(query) } }
    @Namespace private var ns
    static let genres: [(Int, String)] = [(28, "Action"), (878, "Sci-Fi"), (18, "Drama"), (35, "Comedy"), (53, "Thriller"), (27, "Horror"), (12, "Adventure"), (16, "Animation"), (14, "Fantasy"), (10749, "Romance"), (99, "Documentary"), (10752, "War")]

    var body: some View {
        NavigationStack(path: $state.searchPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if scope == .watchlist {
                        if watchlistHits.isEmpty { Image(systemName: "bookmark").font(.system(size: 28)).foregroundStyle(Theme.ink3).frame(maxWidth: .infinity).padding(.top, 60) }
                        else { PosterGrid(items: watchlistHits, ns: ns, source: "wl") }
                    } else if scope == .library {
                        LazyVStack(spacing: 6) {
                            ForEach(files.torrents) { t in LibraryRow(torrent: t).padding(.horizontal, 20) }
                        }
                        .task { if files.torrents.isEmpty { await files.loadAllTorrents() } }
                        .onChange(of: query, initial: true) { _, q in files.searchText = q }
                    } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        LazyVGrid(columns: size == .regular ? [GridItem(.adaptive(minimum: 240), spacing: 14)] : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(Self.genres, id: \.0) { g in
                                NavigationLink(value: Genre(id: g.0, name: g.1)) { GenreTile(genre: Genre(id: g.0, name: g.1)) }
                                    .buttonStyle(.plain)
                                    .matchedTransitionSource(id: "g\(g.0)", in: ns) { $0.clipShape(RoundedRectangle(cornerRadius: 15)) }
                            }
                        }
                        .padding(.horizontal, 20)
                    } else if vm.searchResults.isEmpty && !vm.isLoading {
                        Image(systemName: "magnifyingglass").font(.system(size: 28)).foregroundStyle(Theme.ink3).frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        if let resolved { ResolvedCard(r: resolved).padding(.horizontal, 20).padding(.top, 10).transition(.opacity.combined(with: .scale(scale: 0.98))) }
                        PosterGrid(items: vm.searchResults, ns: ns)
                    }
                }
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .safeAreaPadding(.top, 12)
            .background(Theme.page)
            .navigationTitle("Search")
            .searchable(text: $query, prompt: scope == .all ? "Movies, shows" : scope == .library ? "Your files" : "Your watchlist")
            .searchScopes($scope, activation: .onSearchPresentation) {
                Text("All").tag(Scope.all)
                Text("Library").tag(Scope.library)
                Text("Watchlist").tag(Scope.watchlist)
            }
            .sensoryFeedback(.selection, trigger: scope)
            .navigationDestination(for: Genre.self) { g in GenreScreen(genre: g, ns: ns).navigationTransition(.zoom(sourceID: "g\(g.id)", in: ns)) }
            .navigationDestination(for: Route.self) { r in DetailScreen(item: r.item).navigationTransition(.zoom(sourceID: r.source, in: ns)) }
        }
        .task(id: query) {
            vm.query = query
            try? await Task.sleep(for: .milliseconds(300))
            let q = query.trimmingCharacters(in: .whitespaces)
            async let found: Resolved? = q.count >= 4 ? SmartResolve.resolve(q) : nil
            await vm.performSearch()
            let r = await found
            guard !Task.isCancelled else { return }
            // only when it lands on a season or an episode; a plain title is already the top result
            withAnimation(Theme.enter) { resolved = r?.season != nil ? r : nil }
        }
    }
}

struct GenreTile: View {
    let genre: Genre
    @State private var art: String?
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ArtFill(url: tmdbURL(art, "w500"), height: 112).saturation(0.75)
            Color.black.opacity(0.58)
            Text(genre.name).font(.system(size: 17, weight: .bold)).padding(14)
        }
        .frame(height: 112)
        // lit from one corner (an overlay, so it never changes the tile's size)
        .overlay(alignment: .bottomLeading) { StagePool(strength: 0.9).frame(width: 240, height: 160).offset(x: -60, y: 50) }
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .task { if art == nil { art = (try? await APIService.shared.fetchDiscoverMedia(genreId: genre.id))?.first(where: { $0.backdropPath != nil })?.backdropPath } }
    }
}

struct GenreScreen: View {
    let genre: Genre
    let ns: Namespace.ID
    @StateObject private var vm = GenreViewModel()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            ZStack(alignment: .bottomLeading) {
                ArtFill(url: tmdbURL(vm.media.first(where: { $0.backdropPath != nil })?.backdropPath, "w1280"), height: 300)
                LinearGradient(colors: [Theme.page.opacity(0.3), Theme.page.opacity(0.2), Theme.page], startPoint: .top, endPoint: .bottom) // ui-taste: art-scrim
                Text(genre.name).font(.system(size: 34, weight: .bold)).tracking(-0.5).padding(20)
            }
            PosterGrid(items: vm.media, ns: ns).padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .background(Theme.page)
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topLeading) { Button { dismiss() } label: { GlassCircle(systemName: "chevron.left", size: 44) }.buttonStyle(.plain).padding(.leading, 16).padding(.top, 4) }
        .task { await vm.loadMedia(for: genre.id) }
    }
}

struct PosterGrid: View {
    @EnvironmentObject var state: AppState
    let items: [MediaItem]
    let ns: Namespace.ID
    var source = "grid"
    @Environment(\.horizontalSizeClass) private var size
    var body: some View {
        LazyVGrid(columns: size == .regular ? [GridItem(.adaptive(minimum: 150), spacing: 14)] : Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: size == .regular ? 14 : 10) {
            ForEach(items, id: \.key) { item in
                RouteLink(Route(item: item, source: "\(source)-\(item.key)")) {
                    Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                        .overlay { CachedAsyncImage(url: tmdbURL(item.posterPath, "w342")) { p in if let img = p.image { img.resizable().scaledToFill() } else { Theme.tile } } }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .matchedTransitionSource(id: "\(source)-\(item.key)", in: ns)
                }
                .buttonStyle(.plain).recordsFrame("\(source)-\(item.key)", in: state, item: item)
            }
        }
        .padding(.horizontal, 20)
    }
}

/// The season or episode the words named, with one button to its Sources.
struct ResolvedCard: View {
    @EnvironmentObject var state: AppState
    let r: Resolved
    @State private var frame: CGRect = .zero
    private var line: String {
        guard let s = r.season else { return "" }
        if let e = r.episode { return "Season \(s) · Episode \(e)" }
        if let n = r.seasonName, !n.lowercased().hasPrefix("season") { return "Season \(s) · \(n.capitalized)" }
        return "Season \(s)"
    }
    var body: some View {
        HStack(spacing: 14) {
            AsyncImage(url: tmdbURL(r.item.underlyingMedia.posterPath, "w185")) { $0.resizable().scaledToFill() } placeholder: { Theme.tile }
                .frame(width: 54, height: 80).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(r.item.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                Text(line).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.lamp).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                state.sources = .init(item: r.item, season: r.season, episode: r.episode, from: frame, onGot: {}, fromWine: true)
            } label: {
                Image(systemName: "bolt.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(Theme.wine, in: Circle())
            }
            .buttonStyle(.plain)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .accessibilityLabel("Sources")
        }
        .padding(12)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.lamp.opacity(0.22)))
    }
}
