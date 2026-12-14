import SwiftUI

// v1.9 item 2: ratings chips at the top right (right 96, top 64, 12 apart), native Liquid Glass, 54 tall,
// 17 corners. IMDb, Rotten Tomatoes (fresh or rotten), Popcornmeter and You. The data comes from MDBList, your
// number from Trakt. Every chip holds its slot with a dash until its number arrives, so nothing moves.

struct Ratings: Sendable, Equatable {
    var imdb: Double?
    var tomatoes: Int?
    var popcorn: Int?
}

actor RatingsService {
    static let shared = RatingsService()
    private var cache: [String: Ratings] = [:]

    func ratings(for item: MediaItem) async -> Ratings {
        if let r = cache[item.key] { return r }
        guard let u = URL(string: "https://api.mdblist.com/tmdb/\(item.isShow ? "show" : "movie")/\(item.id)?apikey=\(Secrets.mdblistApiKey)") else { return Ratings() }
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.setValue("Dionysus/1.0", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return Ratings() }
        var out = Ratings()
        for r in j["ratings"] as? [[String: Any]] ?? [] {
            let v = r["value"] as? Double ?? (r["value"] as? Int).map(Double.init)
            switch r["source"] as? String {
            case "imdb": out.imdb = v
            case "tomatoes": out.tomatoes = v.map { Int($0.rounded()) }
            case "popcorn", "tomatoesaudience": if out.popcorn == nil { out.popcorn = v.map { Int($0.rounded()) } }
            default: break
            }
        }
        cache[item.key] = out
        return out
    }
}

struct RatingChips: View {
    let ratings: Ratings
    let mine: Int?

    var body: some View {
        HStack(spacing: 12) {
            chip(have: ratings.imdb != nil) {
                Text("IMDb").font(.system(size: 15, weight: .black)).kerning(-0.2).foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(Color(red: 245 / 255, green: 197 / 255, blue: 24 / 255), in: RoundedRectangle(cornerRadius: 5))
                number(ratings.imdb.map { String(format: "%.1f", $0) }, have: ratings.imdb != nil)
            }
            chip(have: ratings.tomatoes != nil) {
                Tomato(fresh: (ratings.tomatoes ?? 100) >= 60).frame(width: 28, height: 28)
                number(ratings.tomatoes.map { "\($0)%" }, have: ratings.tomatoes != nil)
            }
            chip(have: ratings.popcorn != nil) {
                Popcorn(up: (ratings.popcorn ?? 100) >= 60).frame(width: 28, height: 28)
                number(ratings.popcorn.map { "\($0)%" }, have: ratings.popcorn != nil)
            }
            chip(have: mine != nil) {
                Text("You").font(.system(size: 17, weight: .bold)).foregroundStyle(V1.ink2)
                number(mine.map(String.init), have: mine != nil).frame(minWidth: 30)
            }
        }
        .animation(V1.fade, value: ratings)
        .animation(V1.fade, value: mine)
    }

    private func number(_ s: String?, have: Bool) -> some View {
        Text(s ?? "—").font(.system(size: 23, weight: .bold)).foregroundStyle(have ? V1.ink : V1.ink3)
            .monospacedDigit().contentTransition(.numericText())
    }

    @ViewBuilder private func chip<C: View>(have: Bool, @ViewBuilder _ c: () -> C) -> some View {
        let row = HStack(spacing: 11) { c() }.padding(.horizontal, 18).frame(height: 54)
        if #available(tvOS 26.0, *) {
            row.glassEffect(.regular.tint(Color(white: 0.06).opacity(0.5)), in: .rect(cornerRadius: 17))
        } else {
            row.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
    }
}

/// Drawn on a 28-point grid, from the board's marks.
private struct Tomato: View {
    let fresh: Bool
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 28
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            if fresh {
                ctx.fill(Path(ellipseIn: CGRect(x: 3.5 * k, y: 7 * k, width: 21 * k, height: 19 * k)), with: .color(Color(red: 250 / 255, green: 50 / 255, blue: 10 / 255)))
                var leaf = Path()
                leaf.move(to: p(14, 10.4))
                leaf.addQuadCurve(to: p(6.4, 6.6), control: p(11, 5.2))
                leaf.addQuadCurve(to: p(14, 10.4), control: p(9, 10.4))
                leaf.move(to: p(14, 10.4))
                leaf.addQuadCurve(to: p(21.8, 6.6), control: p(17, 5.0))
                leaf.addQuadCurve(to: p(14, 10.4), control: p(19.2, 10.6))
                ctx.fill(leaf, with: .color(Color(red: 0, green: 161 / 255, blue: 58 / 255)))
            } else {
                let pts: [(CGFloat, CGFloat)] = [(14, 4.5), (16.6, 9.1), (21.7, 7.5), (20.3, 12.6), (24.9, 15.2), (20.3, 17.8), (21.7, 22.9), (16.6, 21.3),
                                                 (14, 25.5), (11.4, 21.3), (6.3, 22.9), (7.7, 17.8), (3.1, 15.2), (7.7, 12.6), (6.3, 7.5), (11.4, 9.1)]
                var s = Path(); s.addLines(pts.map { p($0.0, $0.1) }); s.closeSubpath()
                ctx.fill(s, with: .color(Color(red: 10 / 255, green: 200 / 255, blue: 85 / 255)))
            }
        }
    }
}

private struct Popcorn: View {
    let up: Bool
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 28
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            var cup = Path(); cup.addLines([p(7.5, 11), p(20.5, 11), p(18.7, 24.5), p(9.3, 24.5)]); cup.closeSubpath()
            ctx.fill(cup, with: .color(up ? Color(red: 250 / 255, green: 50 / 255, blue: 10 / 255) : Color(red: 107 / 255, green: 107 / 255, blue: 112 / 255)))
            var st = Path()
            st.move(to: p(10.5, 11)); st.addLine(to: p(11.4, 24.5))
            st.move(to: p(14, 11)); st.addLine(to: p(14, 24.5))
            st.move(to: p(17.5, 11)); st.addLine(to: p(16.6, 24.5))
            ctx.stroke(st, with: .color(.white), lineWidth: 1.6 * k)
            let light = Color(red: 1, green: 224 / 255, blue: 138 / 255), pale = Color(red: 1, green: 241 / 255, blue: 196 / 255)
            ctx.fill(Path(ellipseIn: CGRect(x: 6.5 * k, y: 6 * k, width: 6 * k, height: 6 * k)), with: .color(light))
            ctx.fill(Path(ellipseIn: CGRect(x: 10.6 * k, y: 4 * k, width: 6.8 * k, height: 6.8 * k)), with: .color(pale))
            ctx.fill(Path(ellipseIn: CGRect(x: 15.5 * k, y: 6 * k, width: 6 * k, height: 6 * k)), with: .color(light))
        }
    }
}
