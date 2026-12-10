import SwiftUI

/// What Real-Debrid is downloading right now, for Home's "On stage" card.
@MainActor
final class OnStageModel: ObservableObject {
    @Published var playing: [RealDebridTorrent] = []
    func refresh() async {
        guard let all = try? await APIService.shared.fetchTorrents(page: 1) else { return }
        let live = all.filter { ["downloading", "queued", "magnet_conversion", "compressing", "uploading"].contains($0.status) }
        withAnimation(Theme.standard) { playing = Array(live.prefix(3)) }
    }
    /// Checks often while something is on stage, rarely when nothing is.
    func follow() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(playing.isEmpty ? 30 : 5))
        }
    }
}

/// One download in progress: its poster, its title, a wine-to-tungsten bar and the percent.
struct OnStageCard: View {
    @EnvironmentObject var state: AppState
    let torrent: RealDebridTorrent
    @State private var match: MediaItem?
    private var p: Double { (torrent.progress ?? 0) / 100 }
    var body: some View {
        Button { state.tab = .library } label: {
            HStack(spacing: 12) {
                CachedAsyncImage(url: tmdbURL(match?.posterPath, "w185")) { ph in if let img = ph.image { img.resizable().aspectRatio(contentMode: .fill) } else { Theme.tile } }
                    .frame(width: 40, height: 60).clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(match?.title ?? TitleMatcher.parse(torrent.filename).title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(Int((p * 100).rounded()))%").font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(Theme.lamp)
                            .contentTransition(.numericText(value: p))
                    }
                    GeometryReader { g in
                        Capsule().fill(Color.white.opacity(0.1)).overlay(alignment: .leading) {
                            Capsule().fill(LinearGradient(colors: [Theme.wine, Theme.lamp], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(4, g.size.width * p))
                        }
                    }
                    .frame(height: 4)
                }
            }
            .padding(.leading, 10).padding(.trailing, 14).padding(.vertical, 10)
            .background(LinearGradient(colors: [Theme.lamp.opacity(0.08), Theme.lamp.opacity(0.025)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.lamp.opacity(0.13)))
        }
        .buttonStyle(.plain)
        .animation(Theme.standard, value: p)
        .task(id: "\(torrent.id)|\(MatchOverrides.shared.version)") { match = await TitleMatcher.shared.match(torrent.filename, hash: torrent.hash) }
    }
}
