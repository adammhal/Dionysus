import SwiftUI

/// Watch state on a poster (design language v1.7 item 7), from Trakt:
/// not started shows nothing; in progress, a dot bar along the bottom over a soft scrim (watched dots white,
/// unwatched the title's accent at 45%); done, a 7-dot check in the accent on a dark disc in the corner.
/// A finished show that gets new episodes is in progress again, so it drops the check.
struct WatchMark: View {
    let item: MediaItem
    let width: CGFloat
    @ObservedObject private var trakt = TraktService.shared
    @State private var accent = Theme.lamp
    @State private var total: Int?

    private enum State { case none, progress(Double), done }
    private var state: State {
        switch item {
        case .movie(let m): return trakt.watchedMovieIDs.contains(m.id) ? .done : .none
        case .tvShow(let t):
            guard let seen = trakt.watchedEpisodeCounts[t.id], seen > 0 else { return .none }
            guard let total, total > 0 else { return .progress(0.5) }
            return seen >= total ? .done : .progress(Double(seen) / Double(total))
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            switch state {
            case .none: Color.clear
            case .done: check.padding(10)
            case .progress(let p): bar(p)
            }
        }
        .frame(width: width, alignment: .bottomTrailing)
        .allowsHitTesting(false)
        .task(id: item.key) {
            accent = await Accent.ofArt(item)
            if item.isShow {
                total = await MediaDetailsService.shared.extras(for: item).seasons.filter { $0.number > 0 }.map(\.episodeCount).reduce(0, +)
            }
        }
    }

    private var check: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 18, y: c.y - 18, width: 36, height: 36)), with: .color(Color(red: 10 / 255, green: 10 / 255, blue: 12 / 255).opacity(0.62)))
            let P: [CGPoint] = [CGPoint(x: -8.5, y: -0.5), CGPoint(x: -3, y: 5.5), CGPoint(x: 8.5, y: -6.5)]
            var pts: [CGPoint] = []
            for s in 0..<2 {
                let a = P[s], b = P[s + 1], n = s == 1 ? 4 : 2
                for i in (s == 1 ? 1 : 0)...n { let u = CGFloat(i) / CGFloat(n); pts.append(CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)) }
            }
            for p in pts { ctx.fill(Path(ellipseIn: CGRect(x: c.x + p.x - 1.75, y: c.y + p.y + 0.5 - 1.75, width: 3.5, height: 3.5)), with: .color(accent)) }
        }
        .frame(width: 40, height: 40)
    }

    private func bar(_ f: Double) -> some View {
        Canvas { ctx, size in
            let n = max(2, Int(((size.width - 28) / 11).rounded()))
            for i in 0..<n {
                let u = Double(i) / Double(n - 1), x = 14 + u * (size.width - 28), lit = u <= f + 1e-6
                let r: CGFloat = lit ? 2.6 : 2.1
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: size.height - 14 - r, width: 2 * r, height: 2 * r)),
                         with: .color(lit ? Color.white.opacity(0.95) : accent.opacity(0.45)))
            }
        }
        .frame(width: width, height: 56)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
    }
}
