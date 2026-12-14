import SwiftUI

@main
struct DionysusTVApp: App {
    @StateObject private var router = TVRouter()
    @StateObject private var library = LocalLibrary.shared

    var body: some Scene {
        WindowGroup {
            TVRootView()
                .environmentObject(router)
                .environmentObject(library)
                .preferredColorScheme(.dark)
                .background(Theme.page.ignoresSafeArea())
                .onOpenURL { router.handle($0) }
        }
    }
}

enum TVTab: Hashable { case ask, home, movies, shows, search, library, settings }

/// A request to open the Sources sheet for one title, season and episode.
struct SourcesRequest: Hashable {
    let item: MediaItem
    let season: Int?
    let episode: Int?
    var query: String? = nil
}

/// Holds cross-tab navigation: deep links and the DEBUG launch flags used for screenshots.
@MainActor
final class TVRouter: ObservableObject {
    /// Bumped to rebuild the player in place.
    @Published var playEpoch = 0
    /// The player has landed and covers the screen: the page under it stops drawing (it cost a third of the
    /// frame rate, 2026-12-14). Back brings it back before the dots fly home.
    @Published var pageAway = false
    @Published var tab: TVTab = .home
    @Published var openDetail: MediaItem?
    @Published var openSources: SourcesRequest?
    /// Full-screen trailer for a title (v1.6 item 17).
    @Published var trailer: MediaItem?
    /// Play a title or an episode (the player, spec v1.5).
    @Published var play: PlayRequest?
    /// The page's dots at the moment Play was pressed: the player's sphere is made of them (v1.4 item 1).
    var playOrigin: [CGPoint] = []
    weak var playStage: FieldStage?

    /// Play from a page with a dot field: its dots go to the player, and the cover opens without its own slide.
    func play(_ r: PlayRequest, from stage: FieldStage?) {
        playOrigin = stage?.snapshot() ?? []
        playStage = stage
        stage?.handOff(true)
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { play = r }
    }
    @Published var searchText: String = ""
    /// DEBUG -ask "<words>": runs a request at launch, for screenshots.
    @Published var debugAsk: String?
    /// What is in Ask's field. Kept here so it survives the tab rebuilding its view.
    @Published var askText: String = ""
    #if DEBUG
    /// DEBUG -homeScroll <y>: Home scrolls to this offset at launch.
    var homeScrollY: Double?
    #endif

    init() {
        #if DEBUG
        applyLaunchFlags(ProcessInfo.processInfo.arguments)
        #endif
    }

    /// dionysus://movie/<id>, dionysus://tv/<id>, dionysus://sources/<movie|tv>/<id>?query=...
    func handle(_ url: URL) {
        guard url.scheme == "dionysus" else { return }
        var parts: [String] = []
        if let host = url.host { parts.append(host) }
        parts += url.pathComponents.filter { $0 != "/" }
        guard let kind = parts.first else { return }
        switch kind {
        case "movie", "tv":
            guard parts.count >= 2, let id = Int(parts[1]) else { return }
            tab = .home
            Task { await self.loadDetail(kind: kind, id: id) }
        case "sources":
            guard parts.count >= 3, let id = Int(parts[2]) else { return }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "query" }?.value
            Task {
                guard let item = await self.item(kind: parts[1], id: id) else { return }
                let target = ReleaseMatcher.target(in: query ?? "")
                self.tab = .home
                self.openSources = SourcesRequest(item: item, season: target?.season, episode: target?.episode, query: query)
            }
        default:
            break
        }
    }

    private func loadDetail(kind: String, id: Int) async {
        guard let item = await item(kind: kind, id: id) else { return }
        openDetail = item
    }

    private func item(kind: String, id: Int) async -> MediaItem? {
        do {
            if kind == "movie" { return .movie(try await APIService.shared.fetchMovie(id: id)) }
            return .tvShow(try await APIService.shared.fetchTVShow(id: id))
        } catch {
            return nil
        }
    }

    #if DEBUG
    /// Launch flags for screenshots: -tab search|library|settings, -detail movie:<id>|tv:<id>, -q "<search>", -sources.
    private func applyLaunchFlags(_ args: [String]) {
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let t = value("-tab") {
            switch t {
            case "search": tab = .search
            case "library": tab = .library
            case "settings": tab = .settings
            case "movies": tab = .movies
            case "shows": tab = .shows
            case "home": tab = .home
            default: break
            }
        }
        if let q = value("-q") { searchText = q; tab = .search }
        if let a = value("-ask") { askText = a; tab = .ask }
        if args.contains("-askIdle") { tab = .ask }
        // -homeScroll <y>: scrolls Home to a y offset, for the mid-scroll screenshot.
        if let y = value("-homeScroll"), let v = Double(y) { homeScrollY = v }
        // -sources tv:<id>:<season>:<episode> or movie:<id>
        if let v = value("-sources") {
            let p = v.split(separator: ":").map(String.init)
            if p.count >= 2, let id = Int(p[1]) {
                Task {
                    guard let item = await self.item(kind: p[0], id: id) else { return }
                    self.openSources = SourcesRequest(item: item, season: p.count > 2 ? Int(p[2]) : nil, episode: p.count > 3 ? Int(p[3]) : nil)
                }
            }
        }
        // -play tv:<id>:<season>:<episode> or movie:<id>: straight into the player
        if let v = value("-play") {
            let p = v.split(separator: ":").map(String.init)
            if p.count >= 2, let id = Int(p[1]) {
                Task {
                    guard let item = await self.item(kind: p[0], id: id) else { return }
                    self.play = PlayRequest(item: item, season: p.count > 2 ? Int(p[2]) : nil, episode: p.count > 3 ? Int(p[3]) : nil)
                }
            }
        }
        // -formDemo movie:<id>: Home, then the title opens out of a stand-in card, holds, and closes (Form)
        if let v = value("-formDemo") {
            let p = v.split(separator: ":").map(String.init)
            if p.count >= 2, let id = Int(p[1]) {
                Task {
                    guard let item = await self.item(kind: p[0], id: id) else { return }
                    FormLogo.prefetch(item)
                    if let u = tmdbURL(item.backdropPath ?? item.posterPath, "original") { ArtMemo.warm([u]) }
                    try? await Task.sleep(for: .seconds(6))
                    let r = CGRect(x: 120, y: 690, width: 248, height: 372)
                    FormState.shared.lastCard = ("demo", r); FormState.shared.lastCardRect = r
                    Hitch.shared.start(); Hitch.shared.label = "home idle"
                    try? await Task.sleep(for: .seconds(2))
                    Hitch.shared.label = "form open"
                    FormState.shared.open(item)
                    try? await Task.sleep(for: .seconds(1.6))
                    Hitch.shared.label = "page idle"
                    try? await Task.sleep(for: .seconds(3))
                    Hitch.shared.label = "form close"
                    FormState.shared.back()
                    try? await Task.sleep(for: .seconds(2))
                    Hitch.shared.label = "home after"
                    try? await Task.sleep(for: .seconds(2))
                    Hitch.shared.flush(); log("hitch: done")
                }
            }
        }
        if let d = value("-detail") {
            let parts = d.split(separator: ":")
            if parts.count == 2, let id = Int(parts[1]) {
                let kind = String(parts[0])
                Task { await self.loadDetail(kind: kind, id: id) }
            }
        }
    }
    #endif
}

struct TVRootView: View {
    @EnvironmentObject private var router: TVRouter

    var body: some View {
        ZStack {
        ZStack {
            tabs
                // Form (Home spec §6): Home dims under an opening title and comes back with the close
                .modifier(FormDim())
            FormHost()
        }
            // under the player the page stays on screen (its dots fly into the sphere and back), but out of reach
            .disabled(router.play != nil)
            .opacity(router.pageAway ? 0 : 1)
            .environment(\.fieldsPaused, router.pageAway)
            // every title opens with Form, from any tab
            .onChange(of: router.openDetail) { _, item in
                guard let item else { return }
                FormState.shared.open(item)
                router.openDetail = nil
            }
        if let p = router.play {
            // a layer over the page, not a cover: the page is really there while the dots leave and come home
            PlayerHost(request: p, origin: router.playOrigin, close: {
                router.pageAway = false
                router.playStage?.handOff(false)
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { router.play = nil }
            }, rebuild: { q in
                // a fresh player in place of the old one (new identity: new session, new focus)
                router.playOrigin = []
                router.playEpoch += 1
                router.play = q
            })
            .id("\(p.id)-\(router.playEpoch)")
            .zIndex(1)
        }
        }
        .onAppear {
            PiPKeeper.shared.reopen = { r in router.play = r }
            PiPKeeper.shared.closeScreen = {
                router.pageAway = false
                router.playStage?.handOff(false)
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { router.play = nil }
            }
        }
    }

    private var tabs: some View {
        TabView(selection: $router.tab) {
            Tab("Search", systemImage: "magnifyingglass", value: TVTab.search) { SearchView() }
            Tab("Home", systemImage: "house.fill", value: TVTab.home) { HomeView() }
            Tab("Movies", systemImage: "film.fill", value: TVTab.movies) { HomeView(filter: .movies) }
            Tab("Shows", systemImage: "tv.fill", value: TVTab.shows) { HomeView(filter: .shows) }
            Tab("Library", systemImage: "square.stack.fill", value: TVTab.library) { LibraryView() }
            // Ask is now Argus (Adam, 2026-12-14); its own design comes in a later round
            Tab("Argus", systemImage: "mic.fill", value: TVTab.ask) { AskView() }
            Tab("Settings", systemImage: "gearshape.fill", value: TVTab.settings) { SettingsView() }
        }
        .tabViewStyle(.sidebarAdaptable)
        // play/pause on the Siri Remote, from anywhere: ask
        .onPlayPauseCommand { withAnimation(TV.spring) { router.tab = .ask } }
        .tint(Theme.lamp)
        .fullScreenCover(item: $router.openSources) { SourcesView(request: $0) }
        .fullScreenCover(item: $router.trailer) { TrailerView(item: $0) }

    }
}
