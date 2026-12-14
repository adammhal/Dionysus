import SwiftUI

/// Infuse-style detail: the hero art, the logo, facts as chips, Sources, episodes with a full-season card, cast.
struct DetailScreen: View {
    @EnvironmentObject var state: AppState
    let item: MediaItem
    @StateObject private var tv = TVDetailViewModel()
    @StateObject private var trakt = TraktService.shared
    @StateObject private var discover = TraktDiscover.shared
    @State private var extras = MediaExtras()
    @State private var season = 1
    @State private var overviewOpen = false
    @State private var trailer: URL?
    @State private var providers: WatchProviderCountryResult?
    @State private var tvFrame: CGRect = .zero
    @State private var offset: CGFloat = 0
    @State private var epPosition: Int?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.inSidePanel) private var inPanel
    private var artHeight: CGFloat { size == .regular ? 820 : 640 }

    private var watched: Bool {
        if case .movie(let m) = item { return trakt.watchedMovieIDs.contains(m.id) }
        return false
    }
    private func epWatched(_ s: Int, _ e: Int) -> Bool { trakt.watchedEpisodeIDs.contains("\(item.id)-\(s)-\(e)") }

    var body: some View {
        // shows get the split-screen title page with the season wheel (design language v1.2)
        if item.isShow { ShowScreen(item: item) } else { movie }
    }

    private var movie: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    ArtFill(url: tmdbURL(item.backdropPath, size == .regular ? "original" : "w1280"), height: artHeight)
                    .offset(y: offset < 0 ? offset * 0.5 : 0)
                    // ui-taste: art-scrim (Infuse detail)
                    LinearGradient(stops: [.init(color: Theme.page.opacity(0.5), location: 0), .init(color: .clear, location: 0.2), .init(color: .clear, location: 0.42), .init(color: Theme.page, location: 1)], startPoint: .top, endPoint: .bottom)
                    if size == .regular {
                        // Infuse on iPad: the info sits on the art. Logo and actions on the left, the story and facts on the right.
                        HStack(alignment: .bottom, spacing: 40) {
                            VStack(alignment: .leading, spacing: 18) {
                                LogoImage(item: item, maxWidth: 380, maxHeight: 130, alignment: .leading)
                                actions
                            }
                            .frame(width: 440, alignment: .leading)
                            VStack(alignment: .leading, spacing: 14) { overview; facts }
                                .frame(maxWidth: 520, alignment: .leading)
                        }
                        .padding(.horizontal, 48).padding(.bottom, 40)
                    } else {
                        // the logo stands in the one pool of light
                        StagePool(strength: 0.8).frame(width: 340, height: 170).offset(x: -40, y: -100)
                        LogoImage(item: item, maxWidth: 260, maxHeight: 100, alignment: .leading)
                            .padding(.horizontal, 20).padding(.bottom, 150)
                    }
                }
                .frame(height: artHeight)
                VStack(alignment: .leading, spacing: 18) {
                    if size != .regular { facts }
                    if size != .regular { actions; overview }
                    if item.isShow { episodes }
                    if !extras.cast.isEmpty { cast }
                }
                .frame(maxWidth: size == .regular ? 900 : .infinity, alignment: .leading)
                .padding(.horizontal, size == .regular ? 48 : 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, size == .regular ? 16 : -136)
            }
            .padding(.bottom, 130)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .onScrollGeometryChange(for: CGFloat.self) { -($0.contentOffset.y + $0.contentInsets.top) } action: { _, v in offset = min(0, v) }
        .foldsChrome(state)
        .background(Theme.page)
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topLeading) {
            Button { if inPanel { withAnimation(Theme.morph) { state.side = nil } } else { dismiss() } } label: { GlassCircle(systemName: inPanel ? "xmark" : "chevron.left", size: 44) }.buttonStyle(.plain)
                .padding(.leading, 16).padding(.top, 4)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: overviewOpen)
        .task(id: item.key) {
            extras = await MediaDetailsService.shared.extras(for: item)
            if item.isShow { await tv.fetchDetails(for: item.id); season = extras.seasons.first?.number ?? 1 }
            trailer = (try? await APIService.shared.fetchVideos(for: item.underlyingMedia))?.first(where: { $0.type == "Trailer" })?.youtubeURL
            providers = try? await APIService.shared.fetchWatchProviders(for: item.underlyingMedia)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            SourcesLauncher(item: item, wine: true)
            if trakt.isAuthenticated {
                Button { Task { await discover.toggleWatchlist(item) } } label: {
                    Image(systemName: discover.inWatchlist(item) ? "bookmark.fill" : "bookmark")
                        .contentTransition(.symbolEffect(.replace))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(discover.inWatchlist(item) ? Theme.wine : Theme.ink)
                        .frame(width: 50, height: 50).glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.success, trigger: discover.inWatchlist(item))
                if !item.isShow {
                    Button { Task { await discover.toggleWatched(item) } } label: {
                        Image(systemName: watched ? "checkmark.circle.fill" : "eye")
                            .contentTransition(.symbolEffect(.replace))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(watched ? Theme.ivy : Theme.ink)
                            .frame(width: 50, height: 50).glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .sensoryFeedback(.success, trigger: watched)
                }
            }
            if let trailer { Button { openURL(trailer) } label: { GlassCircle(systemName: "play.fill") }.buttonStyle(.plain) }
            Button { state.whereToWatch = .init(providers: providers, from: tvFrame) } label: { GlassCircle(systemName: "tv.fill") }.buttonStyle(.plain)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tvFrame = $0 }
                .opacity(state.whereToWatch?.from == tvFrame ? 0 : 1)
        }
    }

    @ViewBuilder private var overview: some View {
        if !item.underlyingMedia.overview.isEmpty {
            Text(item.underlyingMedia.overview).font(.system(size: 15)).lineSpacing(3).foregroundStyle(Theme.ink2)
                .lineLimit(overviewOpen ? nil : 3)
                .onTapGesture { withAnimation(Theme.enter) { overviewOpen.toggle() } }
        }
    }

    private var facts: some View {
        FlowRow(spacing: 8) {
            if item.vote > 0 { FactChip(icon: "star.fill", text: String(format: "%.1f", item.vote)) }
            if !item.isShow, let r = extras.runtime, r > 0 { FactChip(icon: "clock", text: r >= 60 ? "\(r / 60)h \(r % 60)m" : "\(r)m") }
            if let g = extras.genres.first { FactChip(text: g.replacingOccurrences(of: "Science Fiction", with: "Sci-Fi").replacingOccurrences(of: "Sci-Fi & Fantasy", with: "Sci-Fi")) }
            if !item.year.isEmpty { FactChip(text: item.year) }
            if watched { FactChip(icon: "checkmark", text: "Watched", positive: true) }
        }
    }

    private var episodes: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Episodes").font(.system(size: 20, weight: .semibold)).padding(.top, 12)
            if extras.seasons.count > 1 {
                SeasonPicker(seasons: extras.seasons.map(\.number), selection: $season)
                    .onChange(of: season) { _, s in Task { await tv.fetchSeason(tvShowId: item.id, seasonNumber: s) } }
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    SeasonPackCard(item: item, season: season, count: extras.seasons.first { $0.number == season }?.episodeCount ?? tv.selectedSeasonDetails?.episodes.count ?? 0)
                    ForEach(tv.selectedSeasonDetails?.episodes ?? []) { ep in
                        EpisodeCard(item: item, ep: ep, watched: epWatched(ep.seasonNumber, ep.episodeNumber))
                            .contextMenu {
                                if trakt.isAuthenticated {
                                    let w = epWatched(ep.seasonNumber, ep.episodeNumber)
                                    Button { Task { await discover.setEpisode(item, season: ep.seasonNumber, episode: ep.episodeNumber, watched: !w) } } label: {
                                        Label(w ? "Mark unwatched" : "Mark watched", systemImage: w ? "eye.slash" : "checkmark.circle")
                                    }
                                }
                            }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 4).scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden).environment(\.stageFocusInset, 20).padding(.horizontal, -20)
            .onScrollGeometryChange(for: Int.self) { Int(max(0, $0.contentOffset.x) / 272) } action: { _, n in epPosition = n }
            .sensoryFeedback(.selection, trigger: epPosition)
        }
    }

    private var cast: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cast").font(.system(size: 20, weight: .semibold)).padding(.top, 12)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(extras.cast) { c in
                        VStack(spacing: 8) {
                            CachedAsyncImage(url: tmdbURL(c.profilePath, "w185")) { p in if let img = p.image { img.resizable().aspectRatio(contentMode: .fill) } else { Theme.tile } }
                                .frame(width: 76, height: 76).clipShape(Circle())
                            Text(c.name).font(.system(size: 12, weight: .medium)).multilineTextAlignment(.center).lineLimit(2).frame(width: 92)
                        }
                        .frame(width: 92)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden).padding(.horizontal, -20)
        }
    }
}

/// The system segmented control (Liquid Glass on iOS 26), used for seasons too.
/// Seasons as a row of names; the chosen one is lit from below like a footlight.
struct SeasonPicker: View {
    let seasons: [Int]
    @Binding var selection: Int
    @Namespace private var lamp
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 22) {
                ForEach(seasons, id: \.self) { s in
                    Button { withAnimation(Theme.morph) { selection = s } } label: {
                        Text(s == 0 ? "Specials" : "Season \(s)")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(s == selection ? Theme.ink : Theme.ink3)
                            .padding(.bottom, 11)
                            .overlay(alignment: .bottom) {
                                if s == selection { Footlight().padding(.horizontal, -6).matchedGeometryEffect(id: "lamp", in: lamp) }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hair).frame(height: 1) }
        .padding(.horizontal, -20)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// First card of a season: get the whole season at once.
struct SeasonPackCard: View {
    let item: MediaItem
    let season: Int
    let count: Int
    @EnvironmentObject var state: AppState
    @State private var frame: CGRect = .zero
    var body: some View {
        Button { state.sources = .init(item: item, season: season, episode: nil, from: frame, onGot: {}, fromCard: true) } label: {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    CachedAsyncImage(url: tmdbURL(item.backdropPath, "w500")) { p in if let img = p.image { img.resizable().aspectRatio(contentMode: .fill) } else { Theme.tile } }
                        .frame(width: 260, height: 146).clipped().opacity(0.35).blur(radius: 2)
                    VStack(spacing: 8) {
                        Image(systemName: "rectangle.stack.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 46, height: 46).background(Theme.wine, in: Circle())
                        if count > 0 { FormatBadge(text: "\(count) ep", solid: true) }
                    }
                }
                .frame(width: 260, height: 146).background(Color(red: 0.1, green: 0.06, blue: 0.09)).clipShape(RoundedRectangle(cornerRadius: 15))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
                Text("Season \(season)").font(.system(size: 15, weight: .medium))
            }
        }
        .buttonStyle(.plain)
    }
}

struct EpisodeCard: View {
    let item: MediaItem
    let ep: Episode
    let watched: Bool
    @EnvironmentObject var state: AppState
    @State private var frame: CGRect = .zero
    var body: some View {
        Button { state.sources = .init(item: item, season: ep.seasonNumber, episode: ep.episodeNumber, from: frame, onGot: {}, fromCard: true) } label: {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .topLeading) {
                    CachedAsyncImage(url: tmdbURL(ep.stillPath ?? item.backdropPath, "w500")) { p in if let img = p.image { img.resizable().aspectRatio(contentMode: .fill) } else { Theme.tile } }
                        .frame(width: 260, height: 146).clipped()
                    HStack {
                        FormatBadge(text: "E\(ep.episodeNumber)").background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))
                        Spacer()
                        if watched { DoneDot(size: 22) }
                    }
                    .padding(10)
                }
                .frame(width: 260, height: 146).clipShape(RoundedRectangle(cornerRadius: 15))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
                .stageFocus()
                Text(ep.name).font(.system(size: 15, weight: .medium)).lineLimit(1).frame(width: 260, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Wrapping row for chips.
struct FlowRow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 400; var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews { let z = s.sizeThatFits(.unspecified); if x + z.width > w, x > 0 { x = 0; y += row + spacing; row = 0 }; x += z.width + spacing; row = max(row, z.height) }
        return CGSize(width: w, height: y + row)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, row: CGFloat = 0
        for s in subviews { let z = s.sizeThatFits(.unspecified); if x + z.width > b.maxX, x > b.minX { x = b.minX; y += row + spacing; row = 0 }; s.place(at: CGPoint(x: x, y: y), proposal: .unspecified); x += z.width + spacing; row = max(row, z.height) }
    }
}

/// Where to watch, as a card in the middle of the screen: logo tiles grouped by stream, rent and buy.
struct WhereToWatchCard: View {
    let providers: WatchProviderCountryResult?
    let close: () -> Void
    @Environment(\.openURL) private var openURL
    private var groups: [(String, [WatchProviderDetail])] {
        [("Stream", providers?.flatrate ?? []), ("Rent", providers?.rent ?? []), ("Buy", providers?.buy ?? [])]
            .map { ($0.0, $0.1.sorted { ($0.displayPriority ?? 99) < ($1.displayPriority ?? 99) }) }.filter { !$0.1.isEmpty }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Image(systemName: "tv.fill").foregroundStyle(Theme.ink2)
                    Spacer()
                    Button(action: close) { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.ink2).frame(width: 32, height: 32).background(Color.white.opacity(0.09), in: Circle()) }.buttonStyle(.plain)
                }
                if groups.isEmpty {
                    Image(systemName: "tv.slash").font(.system(size: 30)).foregroundStyle(Theme.ink3).frame(maxWidth: .infinity).padding(.vertical, 20)
                }
                ForEach(groups, id: \.0) { g in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(g.0).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink2)
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(60), spacing: 14), count: 4), alignment: .leading, spacing: 14) {
                            ForEach(g.1) { p in
                                Button { if let l = providers?.link, let u = URL(string: l) { openURL(u) } } label: {
                                    VStack(spacing: 6) {
                                        CachedAsyncImage(url: tmdbURL(p.logoPath, "w154")) { ph in if let img = ph.image { img.resizable().scaledToFill() } else { Theme.tile } }
                                            .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 13))
                                        Text(p.providerName.replacingOccurrences(of: " with Ads", with: "")).font(.system(size: 11)).foregroundStyle(Theme.ink2).lineLimit(1).frame(width: 60)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 6)
        }
        .scrollIndicators(.hidden)
    }
}
