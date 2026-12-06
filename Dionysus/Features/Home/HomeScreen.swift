import SwiftUI

struct HomeScreen: View {
    @EnvironmentObject var state: AppState
    @StateObject private var vm = HomeViewModel()
    @StateObject private var trakt = TraktDiscover.shared
    @StateObject private var local = LocalLibrary.shared
    @Namespace private var ns
    @State private var heroIndex = 0
    @Environment(\.horizontalSizeClass) private var size
    private var heroHeight: CGFloat { size == .regular ? 760 : 640 }
    @State private var debugSources: MediaItem?

    private var featured: [MediaItem] { Array((vm.trendingMovies.prefix(4) + vm.trendingShows.prefix(2)).filter { $0.backdropPath != nil }) }

    var body: some View {
        NavigationStack(path: $state.homePath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if size == .regular { infuseTop } else { hero }
                    if !trakt.upNext.isEmpty {
                        Shelf(title: "Up next", pitch: 310) { ForEach(trakt.upNext) { UpNextCard(up: $0, ns: ns) } }
                    }
                    if !local.entries.isEmpty {
                        Shelf(title: "Ready to watch", pitch: 310) { ForEach(local.entries.prefix(10)) { ReadyCard(entry: $0, ns: ns) } }
                    }
                    if !trakt.recommended.isEmpty {
                        Shelf(title: "Recommended for you") { ForEach(trakt.recommended, id: \.key) { PosterCell(item: $0, ns: ns, source: "rec") } }
                    }
                    if !trakt.watchlist.isEmpty {
                        Shelf(title: "Watchlist") { ForEach(trakt.watchlist, id: \.key) { PosterCell(item: $0, ns: ns, source: "wl") } }
                    }
                    Shelf(title: "Trending movies") { ForEach(vm.trendingMovies, id: \.key) { PosterCell(item: $0, ns: ns, source: "trend") } }
                    Shelf(title: "Top 10 this week", pitch: 230) {
                        ForEach(Array((vm.trendingMovies + vm.trendingShows).prefix(10).enumerated()), id: \.element.key) { i, item in
                            NavigationLink(value: Route(item: item, source: "top-\(item.key)")) {
                                HStack(alignment: .bottom, spacing: -14) {
                                    Text("\(i + 1)").font(.system(size: 112, weight: .heavy)).tracking(-6).foregroundStyle(Theme.ink.opacity(0.16))
                                        .frame(height: 100, alignment: .bottom)
                                    CachedAsyncImage(url: tmdbURL(item.posterPath, "w342")) { p in if let img = p.image { img.resizable().aspectRatio(contentMode: .fill) } else { Theme.tile } }
                                        .frame(width: 116, height: 174).clipShape(RoundedRectangle(cornerRadius: 8))
                                        .matchedTransitionSource(id: "top-\(item.key)", in: ns)
                                }
                            }
                            .buttonStyle(.plain).recordsFrame("top-\(item.key)", in: state, item: item)
                        }
                    }
                    Shelf(title: "Trending shows") { ForEach(vm.trendingShows, id: \.key) { PosterCell(item: $0, ns: ns, source: "tshow") } }
                    Shelf(title: "Popular movies") { ForEach(vm.popularMovies, id: \.key) { PosterCell(item: $0, ns: ns, source: "pop") } }
                }
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
            .foldsChrome(state, home: true)
            .background(Theme.page)
            .navigationDestination(for: Route.self) { r in
                DetailScreen(item: r.item).navigationTransition(.zoom(sourceID: r.source, in: ns))
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .task {
            if vm.trendingMovies.isEmpty { await vm.loadAllContent() }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-openDetail"), let m = vm.trendingMovies.first { state.homePath.append(Route(item: m, source: "dbg")) }
            if ProcessInfo.processInfo.arguments.contains("-fakeScroll") { try? await Task.sleep(for: .seconds(5)); state.homeScrolled = true }
            if ProcessInfo.processInfo.arguments.contains("-autoSources"), let m = vm.trendingMovies.first { state.sources = .init(item: m, season: nil, episode: nil, from: CGRect(x: 140, y: 560, width: 140, height: 50), onGot: {}) }
            #endif
            await trakt.refresh()
        }
    }

    // Infuse on iPad: a plain title, large landscape cards to start, then coloured category tiles.
    private var infuseTop: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack {
                Text("Home").font(.system(size: 34, weight: .bold)).tracking(-0.5)
                Spacer()
                Button { Task { await vm.loadAllContent(); await trakt.refresh() } } label: { GlassCircle(systemName: "arrow.clockwise", size: 40) }.buttonStyle(.plain)
            }
            .padding(.horizontal, 32).padding(.top, 72)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 16) {
                    ForEach(featured, id: \.key) { item in
                        NavigationLink(value: Route(item: item, source: "feat-\(item.key)")) {
                            VStack(alignment: .leading, spacing: 8) {
                                ZStack {
                                    ArtFill(url: tmdbURL(item.backdropPath, "w780"), height: 214).frame(width: 380)
                                    Image(systemName: "play.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                                        .frame(width: 52, height: 52).glassEffect(.regular, in: Circle())
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 15))
                                .matchedTransitionSource(id: "feat-\(item.key)", in: ns)
                                Text(item.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                Text(item.year).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                            }
                            .frame(width: 380, alignment: .leading)
                        }
                        .buttonStyle(.plain).recordsFrame("feat-\(item.key)", in: state, item: item)
                    }
                }
                .padding(.horizontal, 32).scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
            VStack(alignment: .leading, spacing: 12) {
                Text("Browse").font(.system(size: 20, weight: .semibold)).padding(.horizontal, 32)
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        CategoryTile(title: "Movies", icon: "film.fill", color: Theme.wine) { state.tab = .movies }
                        CategoryTile(title: "TV shows", icon: "tv.fill", color: Theme.grape) { state.tab = .shows }
                        CategoryTile(title: "Watchlist", icon: "bookmark.fill", color: Color(red: 0.24, green: 0.55, blue: 0.2)) { state.tab = .watchlist }
                        CategoryTile(title: "Library", icon: "rectangle.stack.fill", color: Color(red: 0.85, green: 0.45, blue: 0.16)) { state.tab = .library }
                        CategoryTile(title: "Genres", icon: "square.grid.2x2.fill", color: Color(red: 0.2, green: 0.42, blue: 0.82)) { state.tab = .search }
                    }
                    .padding(.horizontal, 32)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var hero: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $heroIndex) {
                ForEach(Array(featured.enumerated()), id: \.element.key) { i, item in
                    ZStack(alignment: .bottom) {
                        NavigationLink(value: Route(item: item, source: "hero-\(item.key)")) {
                            ZStack(alignment: .bottom) {
                                ArtFill(url: tmdbURL(item.backdropPath, size == .regular ? "original" : "w1280"), height: heroHeight)
                                // ui-taste: art-scrim (Apple TV hero)
                                LinearGradient(stops: [.init(color: Theme.page.opacity(0.35), location: 0), .init(color: .clear, location: 0.22), .init(color: .clear, location: 0.5), .init(color: Theme.page.opacity(0.85), location: 0.8), .init(color: Theme.page, location: 1)], startPoint: .top, endPoint: .bottom)
                                LogoImage(item: item, maxWidth: size == .regular ? 420 : 280, maxHeight: size == .regular ? 150 : 104).padding(.bottom, 116)
                            }
                            .matchedTransitionSource(id: "hero-\(item.key)", in: ns)
                            .recordsFrame("hero-\(item.key)", in: state, item: item)
                        }
                        .buttonStyle(.plain)
                        HStack(spacing: 10) {
                            SourcesLauncher(item: item, compact: true)
                            NavigationLink(value: Route(item: item, source: "hero-\(item.key)")) { GlassCircle(systemName: "info") }.buttonStyle(.plain)
                        }
                        .padding(.bottom, 46)
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .sensoryFeedback(.selection, trigger: heroIndex)
            HStack(spacing: 7) {
                ForEach(0..<featured.count, id: \.self) { i in
                    Capsule().fill(i == heroIndex ? Theme.ink : Theme.ink3).frame(width: i == heroIndex ? 18 : 6, height: 6)
                }
            }
            .animation(Theme.standard, value: heroIndex)
            .padding(.bottom, 18)
        }
        .frame(height: heroHeight)
    }
}

struct UpNextCard: View {
    @EnvironmentObject var state: AppState
    let up: TraktDiscover.UpNext
    let ns: Namespace.ID
    var body: some View {
        NavigationLink(value: Route(item: up.show, source: "up-\(up.show.key)")) {
            ZStack(alignment: .bottomLeading) {
                CachedAsyncImage(url: tmdbURL(up.show.backdropPath, "w780")) { p in if let img = p.image { img.resizable().aspectRatio(contentMode: .fill) } else { Theme.tile } }
                    .frame(width: 300, height: 169).clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom) // ui-taste: art-scrim
                HStack(alignment: .bottom) {
                    LogoImage(item: up.show, maxWidth: 140, maxHeight: 40, alignment: .leading)
                    Spacer()
                    FormatBadge(text: "S\(up.season) E\(up.number)", solid: true)
                }
                .padding(.horizontal, 14).padding(.bottom, 22)
                GeometryReader { g in
                    Capsule().fill(.white.opacity(0.22)).overlay(alignment: .leading) {
                        Capsule().fill(.white).frame(width: g.size.width * CGFloat(up.completed) / CGFloat(max(up.aired, 1)))
                    }
                }
                .frame(height: 3).padding(.horizontal, 14).padding(.bottom, 10)
            }
            .frame(width: 300, height: 169).clipShape(RoundedRectangle(cornerRadius: 15))
            .matchedTransitionSource(id: "up-\(up.show.key)", in: ns)
        }
        .buttonStyle(.plain).recordsFrame("up-\(up.show.key)", in: state, item: up.show)
    }
}

struct ReadyCard: View {
    @EnvironmentObject var state: AppState
    let entry: LocalLibrary.Entry
    let ns: Namespace.ID
    var item: MediaItem? {
        if entry.isShow { return .tvShow(TVShow(id: entry.tmdbId, name: entry.title, overview: "", posterPath: entry.posterPath, backdropPath: entry.backdropPath, voteAverage: 0, firstAirDate: nil)) }
        return .movie(Movie(id: entry.tmdbId, title: entry.title, overview: "", posterPath: entry.posterPath, backdropPath: entry.backdropPath, voteAverage: 0, releaseDate: nil))
    }
    var body: some View {
        if let item {
            NavigationLink(value: Route(item: item, source: "ready-\(item.key)")) {
                ZStack {
                    CachedAsyncImage(url: tmdbURL(entry.backdropPath, "w780")) { p in if let img = p.image { img.resizable().aspectRatio(contentMode: .fill) } else { Theme.tile } }
                        .frame(width: 300, height: 169).clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom) // ui-taste: art-scrim
                    VStack {
                        HStack { ResolutionBadge(quality: entry.quality).scaleEffect(0.8, anchor: .topLeading); Spacer() }
                        Spacer()
                        HStack(alignment: .bottom) { LogoImage(item: item, maxWidth: 150, maxHeight: 46, alignment: .leading); Spacer(); DoneDot() }
                    }
                    .padding(12)
                }
                .frame(width: 300, height: 169).clipShape(RoundedRectangle(cornerRadius: 15))
                .matchedTransitionSource(id: "ready-\(item.key)", in: ns)
            }
            .buttonStyle(.plain).recordsFrame("ready-\(item.key)", in: state, item: item)
        }
    }
}

/// A coloured category tile, the way Infuse's Favorites row looks.
struct CategoryTile: View {
    let title: String
    let icon: String
    let color: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 132, height: 84).background(color, in: RoundedRectangle(cornerRadius: 15))
                Text(title).font(.system(size: 13, weight: .medium))
            }
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: title)
    }
}

/// A sidebar page on iPad: all movies, all shows, the watchlist, or recommendations, as a poster grid.
struct CategoryScreen: View {
    @EnvironmentObject var state: AppState
    let kind: AppTab
    @StateObject private var vm = HomeViewModel()
    @StateObject private var trakt = TraktDiscover.shared
    @Namespace private var ns
    @State private var path = NavigationPath()
    private var items: [MediaItem] {
        switch kind {
        case .movies: return vm.trendingMovies + vm.popularMovies.filter { m in !vm.trendingMovies.contains { $0.id == m.id } }
        case .shows: return vm.trendingShows + vm.popularShows.filter { s in !vm.trendingShows.contains { $0.id == s.id } }
        case .watchlist: return trakt.watchlist
        default: return trakt.recommended
        }
    }
    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(kind.title).font(.system(size: 34, weight: .bold)).tracking(-0.5).padding(.horizontal, 20).padding(.top, 72)
                    PosterGrid(items: items, ns: ns, source: "cat\(kind.rawValue)")
                }
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .background(Theme.page)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { r in DetailScreen(item: r.item).navigationTransition(.zoom(sourceID: r.source, in: ns)) }
        }
        .task { if vm.trendingMovies.isEmpty { await vm.loadAllContent() } }
    }
}
