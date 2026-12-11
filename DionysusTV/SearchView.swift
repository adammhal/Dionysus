import SwiftUI

@MainActor
final class SearchModel: ObservableObject {
    @Published var results: [MediaItem] = []
    @Published var resolved: Resolved?
    @Published var stage: MediaItem?

    /// A new keystroke cancels the previous search (the caller uses .task(id:)).
    func run(_ text: String) async {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { results = []; resolved = nil; return }
        try? await Task.sleep(for: .milliseconds(350))
        if Task.isCancelled { return }
        async let found = try? APIService.shared.searchAll(query: query)
        async let smart = query.count >= 4 ? SmartResolve.resolve(query) : nil
        let (items, res) = await (found, smart)
        if Task.isCancelled { return }
        withAnimation(TV.spring) {
            results = items ?? []
            // only when the words land on a season or an episode; a plain title is already the first result
            resolved = res?.season != nil ? res : nil
            if stage == nil || !(results.contains { $0.key == stage?.key }) { stage = resolved?.item ?? results.first }
        }
    }
}

/// Search with the Siri Remote: say or type a title. Words that name a season or an episode
/// ("steel ball run", "the bear s2e4") put that exact target first, one click from its Sources.
struct SearchView: View {
    @EnvironmentObject private var router: TVRouter
    @StateObject private var model = SearchModel()
    @State private var path = NavigationPath()
    private let columns = Array(repeating: GridItem(.fixed(236), spacing: 46, alignment: .top), count: 6)

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                HouseBackdrop(item: model.stage, dim: 0.55)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 54) {
                        if let r = model.resolved { ResolveCard(resolved: r).padding(.horizontal, TV.margin) }
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 64) {
                            ForEach(model.results) { item in
                                ShelfPoster(item: item, width: 236) { model.stage = $0 }
                            }
                        }
                        .padding(.horizontal, TV.margin)
                    }
                    .padding(.top, 30).padding(.bottom, 90)
                }
                .scrollClipDisabled()
            }
            .navigationDestination(for: MediaItem.self) { DetailView(item: $0) }
            .searchable(text: $router.searchText, prompt: "A title, or an episode")
            .task(id: router.searchText) { await model.run(router.searchText) }
            .onChange(of: router.openDetail) { _, newValue in
                guard let newValue else { return }
                path.append(newValue)
                router.openDetail = nil
            }
        }
    }
}

/// The season or episode the words named: its art, its name, and one click to those Sources.
struct ResolveCard: View {
    let resolved: Resolved
    @EnvironmentObject private var router: TVRouter

    private var line: String {
        guard let s = resolved.season else { return "" }
        if let e = resolved.episode { return "Season \(s)  ·  Episode \(e)" }
        if let n = resolved.seasonName, !n.lowercased().hasPrefix("season") { return "Season \(s)  ·  \(n.capitalized)" }
        return "Season \(s)"
    }

    var body: some View {
        Button {
            router.openSources = SourcesRequest(item: resolved.item, season: resolved.season, episode: resolved.episode)
        } label: {
            HStack(spacing: 36) {
                PosterCard(item: resolved.item, width: 150).clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 12) {
                    Text(resolved.item.title).font(.system(size: 40, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(line).font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.lamp)
                }
                Spacer(minLength: 20)
                Image(systemName: "bolt.fill").font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.ink)
                    .frame(width: 84, height: 84).background(Theme.wine, in: Circle())
            }
            .padding(26)
            .frame(maxWidth: 1240, alignment: .leading)
            .background(Color.white.opacity(0.07))
        }
        .buttonStyle(LitCardStyle(radius: 26, lift: 1.03))
    }
}
