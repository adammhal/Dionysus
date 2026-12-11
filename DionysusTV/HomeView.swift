import SwiftUI

@MainActor
final class HomeModel: ObservableObject {
    struct Row: Identifiable {
        let id: String
        let title: String
        let items: [MediaItem]
    }

    struct Active: Identifiable {
        let id: String
        let name: String
        let progress: Double
        let item: MediaItem?
    }

    @Published var rows: [Row] = []
    @Published var active: [Active] = []
    @Published var error: Error?
    /// The title on the set: the first trending title, then whichever poster has focus.
    @Published var stage: MediaItem?

    private static let liveStates: Set<String> = ["downloading", "queued", "magnet_conversion", "compressing", "uploading"]
    private var pending: Task<Void, Never>?

    func load() async {
        let api = APIService.shared
        do {
            async let tm = api.fetchMovies(from: "/trending/movie/week")
            async let ts = api.fetchTVShows(from: "/trending/tv/week")
            async let pm = api.fetchMovies(from: "/movie/popular")
            async let ps = api.fetchTVShows(from: "/tv/popular")
            let (trendingMovies, trendingShows, popularMovies, popularShows) = try await (tm, ts, pm, ps)
            if stage == nil { stage = trendingMovies.first.map(MediaItem.movie) }
            rows = [
                Row(id: "tm", title: "Trending movies", items: trendingMovies.map(MediaItem.movie)),
                Row(id: "ts", title: "Trending shows", items: trendingShows.map(MediaItem.tvShow)),
                Row(id: "pm", title: "Popular movies", items: popularMovies.map(MediaItem.movie)),
                Row(id: "ps", title: "Popular shows", items: popularShows.map(MediaItem.tvShow)),
            ]
            error = nil
        } catch {
            self.error = error
        }
    }

    func loadActive() async {
        guard let torrents = try? await APIService.shared.fetchTorrents(page: 1) else { return }
        var out: [Active] = []
        for t in torrents.filter({ Self.liveStates.contains($0.status) }).prefix(12) {
            let match = await TitleMatcher.shared.match(t.filename, hash: t.hash)
            out.append(Active(id: t.id, name: ReleaseName.readable(t.filename), progress: (t.progress ?? 0) / 100, item: match))
        }
        active = out
    }

    /// The set follows focus, after a short rest, so sweeping across a shelf does not strobe.
    func spotlight(_ item: MediaItem) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled, stage?.key != item.key else { return }
            stage = item
        }
    }
}

struct HomeView: View {
    @StateObject private var model = HomeModel()
    @EnvironmentObject private var router: TVRouter
    @State private var path = NavigationPath()
    @State private var depth: Double = 0

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                HouseBackdrop(item: model.stage, dim: depth)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 46) {
                        if let item = model.stage { StageHeader(item: item) }
                        if !model.active.isEmpty { OnStageShelf(items: model.active) }
                        if let error = model.error { ErrorBanner(error: error) }
                        ForEach(model.rows) { row in
                            Shelf(title: row.title, items: row.items) { model.spotlight($0) }
                        }
                    }
                    .padding(.bottom, 90)
                }
                .scrollClipDisabled()
                .onScrollGeometryChange(for: Double.self) { min(1, max(0, ($0.contentOffset.y + $0.contentInsets.top) / 700)) } action: { _, v in depth = v }
            }
            .navigationDestination(for: MediaItem.self) { DetailView(item: $0) }
            .task {
                await model.load()
                await model.loadActive()
            }
            .onChange(of: router.openDetail) { _, newValue in
                guard let newValue else { return }
                path.append(newValue)
                router.openDetail = nil
            }
        }
    }
}

/// The title on the set: its logo, its facts, two lines about it, and Sources.
struct StageHeader: View {
    let item: MediaItem
    @EnvironmentObject private var router: TVRouter
    @FocusState private var sourcesFocused: Bool
    /// Once per launch: start in the page, on Sources, not in the sidebar.
    private static var placed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            TitleMark(item: item)
            Text(item.meta).font(.system(size: 26, weight: .medium)).foregroundStyle(Theme.ink2)
            Text(item.underlyingMedia.overview).font(.system(size: 26)).foregroundStyle(Theme.ink2).lineLimit(2)
                .frame(maxWidth: 860, alignment: .leading)
            HStack(spacing: 26) {
                Button { router.openSources = SourcesRequest(item: item, season: nil, episode: nil) } label: {
                    Label("Sources", systemImage: "bolt.fill")
                }
                .buttonStyle(ActionStyle(primary: true))
                .focused($sourcesFocused)
                NavigationLink(value: item) { Text("Details") }.buttonStyle(ActionStyle())
            }
            .padding(.top, 8)
        }
        .id(item.key)
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.45), value: item.key)
        .padding(.leading, TV.margin)
        .frame(height: 640, alignment: .bottomLeading)
        .focusSection()
        .defaultFocus($sourcesFocused, true)
        .task {
            guard !Self.placed else { return }
            Self.placed = true
            try? await Task.sleep(for: .milliseconds(250))
            sourcesFocused = true
        }
    }
}

/// What is downloading right now: the poster, and a lamp line filling under it.
struct OnStageShelf: View {
    let items: [HomeModel.Active]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ShelfTitle(text: "On stage")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 44) {
                    ForEach(items) { a in
                        VStack(alignment: .leading, spacing: 18) {
                            Button {} label: {
                                Group {
                                    if let item = a.item { PosterCard(item: item, width: 200) }
                                    else { Theme.tile.frame(width: 200, height: 300).overlay(Text(a.name).font(.system(size: 19)).foregroundStyle(Theme.ink2).padding(14)) }
                                }
                            }
                            .buttonStyle(LitCardStyle())
                            Capsule().fill(Color.white.opacity(0.12)).frame(width: 200, height: 6)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Theme.lamp).frame(width: 200 * max(0.03, a.progress), height: 6)
                                }
                            Text("\(Int(a.progress * 100))%").font(.system(size: 21, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.ink2)
                        }
                    }
                }
                .padding(.horizontal, TV.margin).padding(.top, 30).padding(.bottom, 6)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}
