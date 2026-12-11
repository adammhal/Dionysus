import SwiftUI

@main
struct DionysusWatchApp: App {
    @State private var state = WatchState.shared
    init() { KeySync.shared.start(); _ = VoiceCapture.shared }

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $state.path) {
                HomeView()
                    .navigationDestination(for: WatchRoute.self) { route in
                        switch route {
                        case .results(let q): ResultsView(query: q)
                        case .show(let item): ShowView(item: item)
                        case .sources(let pick): SourcesView(pick: pick)
                        case .library: LibraryView()
                        case .episodes(let item, let season, let count): EpisodeView(item: item, season: season, count: count)
                        case .choose(let items): ChooseView(items: items)
                        }
                    }
            }
            .environment(state)
            .tint(Theme.wine)
            #if DEBUG
            .task {
                // DEBUG: -ask "add game of thrones" runs a command at launch, for the simulator.
                let args = ProcessInfo.processInfo.arguments
                if let i = args.firstIndex(of: "-ask"), i + 1 < args.count { state.run(args[i + 1]) }
            }
            #endif
        }
    }
}
