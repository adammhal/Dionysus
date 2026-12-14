import SwiftUI
import AVKit

// Title page v2 (spec v1.9, board r28-title-v2): everything below the keys. Trailers & Extras, Cast & Crew,
// Reviews (spoilers blurred until revealed), the collection, More Like This, Information.

struct TitleInfo: Sendable {
    struct Video: Identifiable, Sendable { let id: String; let name: String; let kind: String }
    struct Person: Identifiable, Sendable { let id: Int; let name: String; let role: String; let profilePath: String? }
    struct Review: Identifiable, Sendable { let id: Int; let user: String; let text: String; let spoiler: Bool }
    struct Fact: Identifiable, Sendable { var id: String { label }; let label: String; let value: String }
    var runtime: Int?
    var genres: [String] = []
    var certification: String?
    var videos: [Video] = []
    var people: [Person] = []
    var reviews: [Review] = []
    var collection: (name: String, films: [MediaItem])?
    var more: [MediaItem] = []
    var facts: [Fact] = []
}

/// One TMDB call per title (details with videos, credits, recommendations and ratings appended) plus Trakt comments.
actor TitleInfoService {
    static let shared = TitleInfoService()
    private var cache: [String: TitleInfo] = [:]

    func info(for item: MediaItem) async -> TitleInfo {
        if let hit = cache[item.key] { return hit }
        var out = TitleInfo()
        let key = SettingsManager.shared.tmdbApiKey
        let kind = item.isShow ? "tv" : "movie"
        let extra = item.isShow ? "videos,aggregate_credits,recommendations,content_ratings,external_ids" : "videos,credits,recommendations,release_dates"
        guard let u = URL(string: "https://api.themoviedb.org/3/\(kind)/\(item.id)?api_key=\(key)&append_to_response=\(extra)"),
              let (d, _) = try? await URLSession.shared.data(from: u),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return out }

        // videos: trailers first, then teasers, clips and featurettes; YouTube only (our player resolves them)
        let vids = ((j["videos"] as? [String: Any])?["results"] as? [[String: Any]] ?? []).filter { ($0["site"] as? String) == "YouTube" }
        let order = ["Trailer", "Teaser", "Clip", "Featurette", "Behind the Scenes"]
        out.videos = vids.compactMap { v -> TitleInfo.Video? in
            guard let k = v["key"] as? String, let n = v["name"] as? String, let t = v["type"] as? String, order.contains(t) else { return nil }
            return TitleInfo.Video(id: k, name: n, kind: t)
        }.sorted { (order.firstIndex(of: $0.kind) ?? 9) < (order.firstIndex(of: $1.kind) ?? 9) }.prefix(12).map { $0 }

        // people: the director (or creator) first, then the cast in billing order
        if item.isShow {
            let creators = (j["created_by"] as? [[String: Any]] ?? []).prefix(2).compactMap { c -> TitleInfo.Person? in
                guard let id = c["id"] as? Int, let n = c["name"] as? String else { return nil }
                return TitleInfo.Person(id: id, name: n, role: "Creator", profilePath: c["profile_path"] as? String)
            }
            let cast = ((j["aggregate_credits"] as? [String: Any])?["cast"] as? [[String: Any]] ?? []).prefix(16).compactMap { c -> TitleInfo.Person? in
                guard let id = c["id"] as? Int, let n = c["name"] as? String else { return nil }
                let role = ((c["roles"] as? [[String: Any]])?.first?["character"] as? String) ?? ""
                return TitleInfo.Person(id: id, name: n, role: role, profilePath: c["profile_path"] as? String)
            }
            out.people = creators + cast
        } else {
            let credits = j["credits"] as? [String: Any]
            let directors = (credits?["crew"] as? [[String: Any]] ?? []).filter { ($0["job"] as? String) == "Director" }.prefix(2).compactMap { c -> TitleInfo.Person? in
                guard let id = c["id"] as? Int, let n = c["name"] as? String else { return nil }
                return TitleInfo.Person(id: id, name: n, role: "Director", profilePath: c["profile_path"] as? String)
            }
            let cast = (credits?["cast"] as? [[String: Any]] ?? []).prefix(16).compactMap { c -> TitleInfo.Person? in
                guard let id = c["id"] as? Int, let n = c["name"] as? String else { return nil }
                return TitleInfo.Person(id: id, name: n, role: c["character"] as? String ?? "", profilePath: c["profile_path"] as? String)
            }
            out.people = directors + cast
        }

        out.genres = (j["genres"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        // runtime and certification
        if item.isShow {
            out.runtime = (j["episode_run_time"] as? [Int])?.first
            out.certification = ((j["content_ratings"] as? [String: Any])?["results"] as? [[String: Any]] ?? []).first { ($0["iso_3166_1"] as? String) == "US" }?["rating"] as? String
        } else {
            out.runtime = j["runtime"] as? Int
            let us = ((j["release_dates"] as? [String: Any])?["results"] as? [[String: Any]] ?? []).first { ($0["iso_3166_1"] as? String) == "US" }
            out.certification = (us?["release_dates"] as? [[String: Any]] ?? []).compactMap { $0["certification"] as? String }.first { !$0.isEmpty }
        }

        // More Like This
        out.more = ((j["recommendations"] as? [String: Any])?["results"] as? [[String: Any]] ?? []).prefix(16).compactMap { r -> MediaItem? in
            guard let data = try? JSONSerialization.data(withJSONObject: r) else { return nil }
            let dec = JSONDecoder()
            if item.isShow { return (try? dec.decode(TVShow.self, from: data)).map(MediaItem.tvShow) }
            return (try? dec.decode(Movie.self, from: data)).map(MediaItem.movie)
        }

        // the collection (films)
        if !item.isShow, let c = j["belongs_to_collection"] as? [String: Any], let cid = c["id"] as? Int,
           let col = try? await APIService.shared.fetchCollection(id: cid) {
            let films = col.parts.filter { $0.id != item.id }.sorted { ($0.releaseDate ?? "") < ($1.releaseDate ?? "") }.map(MediaItem.movie)
            if !films.isEmpty { out.collection = (col.name, films) }
        }

        // Information
        var f: [TitleInfo.Fact] = []
        if let s = (j["production_companies"] as? [[String: Any]])?.first?["name"] as? String { f.append(.init(label: "Studio", value: s)) }
        if let s = (j["networks"] as? [[String: Any]])?.first?["name"] as? String { f.append(.init(label: "Network", value: s)) }
        if let r = (j["release_date"] ?? j["first_air_date"]) as? String, let d = Self.isoDay.date(from: r) {
            f.append(.init(label: item.isShow ? "First aired" : "Released", value: d.formatted(.dateTime.month(.wide).day().year())))
        }
        if item.isShow, let n = j["number_of_seasons"] as? Int, let e = j["number_of_episodes"] as? Int { f.append(.init(label: "Seasons", value: "\(n) · \(e) episodes")) }
        if let rt = out.runtime, rt > 0 { f.append(.init(label: "Runtime", value: Self.duration(rt))) }
        if let c = out.certification { f.append(.init(label: "Rated", value: c)) }
        if let c = (j["production_countries"] as? [[String: Any]])?.first?["name"] as? String { f.append(.init(label: "Country", value: c)) }
        if let l = j["original_language"] as? String { f.append(.init(label: "Original language", value: Locale.current.localizedString(forLanguageCode: l) ?? l)) }
        let spoken = (j["spoken_languages"] as? [[String: Any]] ?? []).compactMap { $0["english_name"] as? String }
        if !spoken.isEmpty { f.append(.init(label: "Spoken languages", value: spoken.prefix(4).joined(separator: ", "))) }
        if let b = j["budget"] as? Int, b > 0 { f.append(.init(label: "Budget", value: Self.money(b))) }
        if let b = j["revenue"] as? Int, b > 0 { f.append(.init(label: "Box office", value: Self.money(b))) }
        out.facts = f

        out.reviews = await Self.traktComments(item)
        cache[item.key] = out
        return out
    }

    private static let isoDay: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    static func duration(_ m: Int) -> String { m >= 60 ? "\(m / 60) hr \(m % 60) min" : "\(m) min" }
    static func money(_ v: Int) -> String { v >= 1_000_000_000 ? String(format: "$%.1fB", Double(v) / 1e9) : "$\(v / 1_000_000)M" }

    /// Reviews are Trakt comments (the longer, liked ones), with Trakt's own spoiler flag.
    private static func traktComments(_ item: MediaItem) async -> [TitleInfo.Review] {
        func get(_ path: String) async -> Any? {
            guard let url = URL(string: "https://api.trakt.tv\(path)") else { return nil }
            var r = URLRequest(url: url)
            r.setValue("2", forHTTPHeaderField: "trakt-api-version")
            r.setValue(Secrets.traktClientID, forHTTPHeaderField: "trakt-api-key")
            guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try? JSONSerialization.jsonObject(with: d)
        }
        let kind = item.isShow ? "show" : "movie"
        guard let hits = await get("/search/tmdb/\(item.id)?type=\(kind)") as? [[String: Any]],
              let ids = (hits.first?[kind] as? [String: Any])?["ids"] as? [String: Any], let trakt = ids["trakt"] as? Int,
              let rows = await get("/\(kind)s/\(trakt)/comments/likes?limit=20") as? [[String: Any]] else { return [] }
        return rows.compactMap { c -> TitleInfo.Review? in
            guard let id = c["id"] as? Int, let text = c["comment"] as? String, text.count > 60 else { return nil }
            let user = ((c["user"] as? [String: Any])?["username"] as? String) ?? "Trakt"
            return TitleInfo.Review(id: id, user: user, text: text, spoiler: (c["spoiler"] as? Bool) == true || text.contains("[spoiler]"))
        }.prefix(10).map { $0 }
    }
}

// MARK: - Sections

/// Where focus is below the keys: a section and a column in it.
enum SectionSpot: Hashable { case cell(section: Int, column: Int) }

struct TitleSections: View, Equatable {
    /// Redrawn only when what it shows changes: never because focus moved (each move rebuilt all six rows, one slow
    /// frame per press, 2026-12-14).
    static func == (a: TitleSections, b: TitleSections) -> Bool {
        a.item.key == b.item.key && (a.info == nil) == (b.info == nil) && a.tint == b.tint
    }
    let item: MediaItem
    let info: TitleInfo?
    let tint: Color
    var focus: FocusState<SectionSpot?>.Binding
    let stage: FieldStage
    let openTitle: (MediaItem) -> Void
    let playVideo: (TitleInfo.Video) -> Void
    let openReview: (TitleInfo.Review) -> Void
    /// Each section's top in the page's own space, so the page can slide the focused one under the sticky logo.
    var onTop: (Int, CGRect) -> Void = { _, _ in }

    struct Section: Identifiable { let id: String; let title: String }
    var sections: [Section] {
        guard let i = info else { return [] }
        var s: [Section] = []
        if !i.videos.isEmpty { s.append(.init(id: "videos", title: "Trailers & Extras")) }
        if !i.people.isEmpty { s.append(.init(id: "people", title: "Cast & Crew")) }
        if !i.reviews.isEmpty { s.append(.init(id: "reviews", title: "Reviews")) }
        if let c = i.collection { s.append(.init(id: "collection", title: c.name)) }
        if !i.more.isEmpty { s.append(.init(id: "more", title: "More Like This")) }
        if !i.facts.isEmpty { s.append(.init(id: "facts", title: "Information")) }
        return s
    }

    /// Sections are added one at a time, a frame or so apart, so building them never costs one long frame.
    @State private var shown = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 46) {
            ForEach(Array(sections.prefix(shown).enumerated()), id: \.element.id) { n, s in
                VStack(alignment: .leading, spacing: 18) {
                    Text(s.title).font(.system(size: 28, weight: .bold))
                        .foregroundStyle(V1.ink)
                        .padding(.leading, 120)
                    row(s.id, n)
                }
                .id(s.id)
                // the height only: it never changes as the page slides, so this does not fire on every frame of a slide
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onTop(n, CGRect(x: 0, y: 0, width: 1, height: $0)) }
            }
        }
        .padding(.bottom, 160)
        .task(id: sections.count) {
            while shown < sections.count {
                withAnimation(V1.fade) { shown += 1 }
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
        // measured against the sections' own stack, which moves with them: measured against the page, the page's
        // slide fed back into the measure and the two chased each other forever (the app froze, 2026-12-14)
        .coordinateSpace(name: "sections")
    }


    private func row(_ id: String, _ n: Int) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: id == "people" ? 20 : 30) { cells(id, n) }
                .padding(.horizontal, 120).padding(.vertical, 24)
        }
        .scrollClipDisabled()
        .focusSection()
    }

    @ViewBuilder private func cells(_ id: String, _ n: Int) -> some View {
        if id == "videos" {
            ForEach(Array((info?.videos ?? []).enumerated()), id: \.element.id) { k, v in
                Button { playVideo(v) } label: { VideoCard(video: v) }
                    .buttonStyle(SectionCard()).focused(focus, equals: SectionSpot.cell(section: n, column: k))
            }
        } else if id == "people" {
            ForEach(Array((info?.people ?? []).enumerated()), id: \.offset) { k, p in
                Button {} label: { PersonFace(person: p, tint: tint) }
                    .buttonStyle(SectionCard(scale: 1)).focused(focus, equals: SectionSpot.cell(section: n, column: k))
            }
        } else if id == "reviews" {
            ForEach(Array((info?.reviews ?? []).enumerated()), id: \.element.id) { k, r in
                Button { openReview(r) } label: { ReviewCard(review: r, tint: tint) }
                    .buttonStyle(SectionCard(scale: 1.04)).focused(focus, equals: SectionSpot.cell(section: n, column: k))
            }
        } else if id == "collection" || id == "more" {
            let items: [MediaItem] = id == "more" ? (info?.more ?? []) : (info?.collection?.films ?? [])
            ForEach(Array(items.enumerated()), id: \.element.key) { k, m in
                Button { openTitle(m) } label: { SectionPoster(item: m) }
                    .buttonStyle(SectionCard(scale: 1)).focused(focus, equals: SectionSpot.cell(section: n, column: k))
            }
        } else {
            // Information: one focusable block, so the page can reach the end
            Button {} label: { FactsGrid(facts: info?.facts ?? []) }
                .buttonStyle(SectionCard(scale: 1)).focused(focus, equals: SectionSpot.cell(section: n, column: 0))
        }
    }
}

/// Focus for a section card: a spring lift (×1.07 by default) with the shadow only while focused.
private struct SectionCard: ButtonStyle {
    var scale: CGFloat = 1.07
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, scale: scale) }
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let scale: CGFloat
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .environment(\.sectionFocused, focused)
                .scaleEffect(focused ? scale : 1)
                .shadow(color: .black.opacity(focused && scale > 1 && !SectionFX.flat ? 0.6 : 0), radius: SectionFX.flat ? 0 : 26, y: 20)
                .animation(.spring(response: 0.4, dampingFraction: 0.7), value: focused)
        }
    }
}
private struct SectionFocusedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var sectionFocused: Bool { get { self[SectionFocusedKey.self] } set { self[SectionFocusedKey.self] = newValue } } }

/// A trailer or extra: its YouTube still, 400 x 225, the name and kind below.
private struct VideoCard: View {
    let video: TitleInfo.Video
    @Environment(\.sectionFocused) private var focused
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Art(url: URL(string: "https://i.ytimg.com/vi/\(video.id)/hqdefault.jpg"))
                .frame(width: 400, height: 225).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay { Image(systemName: "play.fill").font(.system(size: 34, weight: .bold)).foregroundStyle(.white.opacity(focused ? 1 : 0.7)) }
            VStack(alignment: .leading, spacing: 3) {
                Text(video.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(focused ? V1.ink : V1.ink2).lineLimit(1)
                Text(video.kind).font(.system(size: 17)).foregroundStyle(V1.ink3)
            }
            .frame(width: 400, alignment: .leading)
        }
    }
}

/// A face, 150 round, the name in the title's colour while focused.
private struct PersonFace: View {
    let person: TitleInfo.Person
    let tint: Color
    @Environment(\.sectionFocused) private var focused
    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Color(white: 0.11))
                if person.profilePath != nil { Art(url: tmdbURL(person.profilePath, "w185")).clipShape(Circle()) }
                else { Text(person.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()).font(.system(size: 40, weight: .bold)).foregroundStyle(V1.ink3) }
            }
            .frame(width: 150, height: 150)
            .scaleEffect(focused ? 1.1 : 1)
            .shadow(color: .black.opacity(focused && !SectionFX.flat ? 0.6 : 0), radius: SectionFX.flat ? 0 : 24, y: 18)
            .animation(.spring(response: 0.4, dampingFraction: 0.7), value: focused)
            VStack(spacing: 3) {
                Text(person.name).font(.system(size: 19, weight: .semibold)).foregroundStyle(focused ? tint : V1.ink2).lineLimit(1)
                Text(person.role).font(.system(size: 16)).foregroundStyle(V1.ink3).lineLimit(1)
            }
            .frame(width: 170)
        }
    }
}

/// A review card, 600 x 250. A spoiler is blurred 7 px and carries a SPOILERS chip; the panel reveals it.
private struct ReviewCard: View {
    let review: TitleInfo.Review
    let tint: Color
    @Environment(\.sectionFocused) private var focused
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Text(review.user).font(.system(size: 20, weight: .bold)).foregroundStyle(V1.ink).lineLimit(1).frame(maxWidth: 260, alignment: .leading)
                Spacer(minLength: 0)
                if review.spoiler {
                    Text("SPOILERS").font(.system(size: 14, weight: .heavy)).kerning(0.4).foregroundStyle(Color(white: 0.07))
                        .padding(.horizontal, 8).padding(.vertical, 3).background(tint, in: RoundedRectangle(cornerRadius: 7))
                }
                Text("Trakt").font(.system(size: 16, weight: .semibold)).foregroundStyle(V1.ink3)
            }
            .frame(height: 30)
            Text(Self.clean(review.text)).font(.system(size: 19)).lineSpacing(5).foregroundStyle(V1.ink2).lineLimit(5)
                .blur(radius: review.spoiler ? 7 : 0)
        }
        .padding(.horizontal, 30).padding(.vertical, 26)
        .frame(width: 600, height: 250, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(focused ? 0.11 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.06), lineWidth: 1))
    }
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "[spoiler]", with: "").replacingOccurrences(of: "[/spoiler]", with: "")
            .replacingOccurrences(of: "*", with: "").replacingOccurrences(of: ">", with: "")
    }
}

private struct SectionPoster: View {
    let item: MediaItem
    @Environment(\.sectionFocused) private var focused
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PosterCard(item: item, width: 220)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .scaleEffect(focused ? 1.09 : 1)
                .shadow(color: .black.opacity(focused && !SectionFX.flat ? 0.65 : 0), radius: SectionFX.flat ? 0 : 30, y: 28)
                .animation(.spring(response: 0.4, dampingFraction: 0.68), value: focused)
            Text(item.title).font(.system(size: 19, weight: .semibold)).foregroundStyle(V1.ink).lineLimit(1)
                .frame(width: 230, alignment: .leading).opacity(focused ? 1 : 0).offset(y: focused ? 8 : 0)
                .animation(.easeOut(duration: 0.25), value: focused)
        }
    }
}

private struct FactsGrid: View {
    let facts: [TitleInfo.Fact]
    var body: some View {
        let cols = [GridItem(.fixed(380), alignment: .topLeading), GridItem(.fixed(380), alignment: .topLeading), GridItem(.fixed(380), alignment: .topLeading), GridItem(.fixed(380), alignment: .topLeading)]
        LazyVGrid(columns: cols, alignment: .leading, spacing: 26) {
            ForEach(facts) { f in
                VStack(alignment: .leading, spacing: 6) {
                    Text(f.label).font(.system(size: 17, weight: .semibold)).foregroundStyle(V1.ink3)
                    Text(f.value).font(.system(size: 22, weight: .medium)).foregroundStyle(V1.ink).lineLimit(2)
                }
            }
        }
        .frame(width: 1600, alignment: .leading)
    }
}

/// A review in full, in a glass panel; a spoiler stays blurred until the first Enter.
struct ReviewPanel: View {
    let review: TitleInfo.Review
    let tint: Color
    let close: () -> Void
    @State private var revealed = false
    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    Text(review.user).font(.system(size: 28, weight: .bold)).foregroundStyle(V1.ink)
                    if review.spoiler && !revealed {
                        Text("SPOILERS").font(.system(size: 16, weight: .heavy)).foregroundStyle(Color(white: 0.07))
                            .padding(.horizontal, 9).padding(.vertical, 4).background(tint, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                ScrollView {
                    Text(ReviewCard.clean(review.text)).font(.system(size: 24)).lineSpacing(8).foregroundStyle(V1.ink2)
                        .blur(radius: review.spoiler && !revealed ? 7 : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 640)
                Button { if review.spoiler && !revealed { withAnimation(.easeOut(duration: 0.3)) { revealed = true } } else { close() } } label: {
                    Text(review.spoiler && !revealed ? "Reveal" : "Done").font(.system(size: 24, weight: .semibold)).frame(width: 200, height: 60)
                }
                .v1Key(primary: false, tint: tint, corner: 18)
            }
            .padding(48)
            .frame(width: 1300, alignment: .leading)
            .modifier(ReviewGlass())
        }
        .onExitCommand { close() }
    }
}

private struct ReviewGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(tvOS 26.0, *) { content.glassEffect(.regular.tint(.black.opacity(0.45)), in: .rect(cornerRadius: 40)) }
        else { content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 40)) }
    }
}

/// A trailer or extra, full screen in the system player.
struct VideoPlayerView: View {
    let video: TitleInfo.Video
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player { SystemPlayer(player: player).ignoresSafeArea() }
            else { WaitRing(colour: Theme.lamp) }
        }
        .task {
            // resolved on the device (YouTubeKit), like the hero trailer
            guard let st = try? await TrailerService.resolve(video.id),
                  let it = try? await TrailerService.playerItem(st) else { dismiss(); return }
            let p = AVPlayer(playerItem: it); player = p; p.play()
        }
        .onDisappear { player?.pause() }
    }
}

enum TitleSectionsCount {
    static func of(_ i: TitleInfo?) -> Int {
        guard let i else { return 0 }
        return [!i.videos.isEmpty, !i.people.isEmpty, !i.reviews.isEmpty, i.collection != nil, !i.more.isEmpty, !i.facts.isEmpty].filter { $0 }.count
    }
}

enum SectionFX {
    #if DEBUG
    static let flat = ProcessInfo.processInfo.arguments.contains("-flat")
    #else
    static let flat = false
    #endif
}

/// A film's title page below its top: the sections, and the slide that brings the focused one up. It owns the focus
/// inside the sections, so a move between them redraws this and the sections only.
struct FilmPage<Header: View>: View {
    let header: Header
    let size: CGSize
    let item: MediaItem
    let info: TitleInfo?
    let tint: Color
    let stage: FieldStage
    let openTitle: (MediaItem) -> Void
    let playVideo: (TitleInfo.Video) -> Void
    let openReview: (TitleInfo.Review) -> Void
    @Binding var inSections: Bool
    var debugSection: Int?
    @Binding var cycle: Bool
    /// A show's extras: set to bring focus to the first section; Up from it hands back to the wheel.
    var enter: Binding<Bool> = .constant(false)
    var onLeaveTop: (() -> Void)? = nil
    @FocusState private var sfocus: SectionSpot?
    @State private var heights: [Int: CGFloat] = [:]
    @State private var fake: Int?

    /// Every section's title lands on the same line (330). Where a section sits comes from the heights alone (760,
    /// then each section and a 46 gap): a measured position includes the slide on the TV, and fed back into it the
    /// app froze chasing itself (2026-12-14).
    private var shift: CGFloat {
        var at: Int?
        if case .cell(let s, _)? = sfocus { at = s } else { at = fake ?? debugSection }
        guard let s = at, heights[s] != nil else { return 0 }
        let y = 760 + (0..<s).reduce(CGFloat(0)) { $0 + (heights[$1] ?? 0) + 46 }
        return min(0, 330 - y)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            TitleSections(item: item, info: info, tint: tint, focus: $sfocus, stage: stage,
                          openTitle: openTitle, playVideo: playVideo, openReview: openReview,
                          onTop: { n, r in if heights[n] != r.height { heights[n] = r.height } })
                .equatable()
                .formPart(.sections)
        }
        .offset(y: shift)
        // critically damped: the page settles without bouncing past and back
        .animation(.smooth(duration: 0.5), value: shift)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .onChange(of: sfocus == nil && debugSection == nil) { _, out in if inSections == out { inSections = !out } }
        .onChange(of: enter.wrappedValue) { _, go in
            guard go else { return }
            enter.wrappedValue = false
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(60)); sfocus = .cell(section: 0, column: 0) }
        }
        .onMoveCommand { d in if d == .up, case .cell(0, _)? = sfocus { onLeaveTop?() } }
        #if DEBUG
        .onChange(of: cycle) { _, go in
            guard go else { return }
            Task { @MainActor in
                let n = TitleSectionsCount.of(info)
                Hitch.shared.label = "down into sections"
                sfocus = .cell(section: 0, column: 0)
                try? await Task.sleep(for: .milliseconds(400))
                let only = ProcessInfo.processInfo.arguments.contains("-shiftOnly")
                if only { sfocus = nil }
                for s in Array(0..<n) + Array((0..<n).reversed()) {
                    Hitch.shared.label = "section \(s)"
                    if only { fake = s } else { sfocus = .cell(section: s, column: 0) }
                    try? await Task.sleep(for: .milliseconds(1300))
                }
                Hitch.shared.label = "across row 0"
                for c in [1, 2, 3, 2, 1, 0] { sfocus = .cell(section: 0, column: c); try? await Task.sleep(for: .milliseconds(600)) }
                cycle = false
            }
        }
        #endif
    }
}
