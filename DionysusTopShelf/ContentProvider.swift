import TVServices

/// Top Shelf: what is trending today as full-screen theatre art (the logo baked into the server's shelf image).
/// Selecting it opens the title's page; Play opens its Sources.
class ServiceProvider: TVTopShelfContentProvider {

    override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
        Task { completionHandler(await content()) }
    }

    private func content() async -> TVTopShelfContent? {
        let api = APIService.shared
        async let m = try? api.fetchMovies(from: "/trending/movie/day")
        async let t = try? api.fetchTVShows(from: "/trending/tv/day")
        let movies = (await m ?? []).map(MediaItem.movie), shows = (await t ?? []).map(MediaItem.tvShow)
        // movies and shows taken in turn, only titles with art, twelve at most
        var picks: [MediaItem] = []
        for i in 0..<max(movies.count, shows.count) {
            for list in [movies, shows] where i < list.count && list[i].backdropPath != nil { picks.append(list[i]) }
        }
        picks = Array(picks.prefix(12))
        guard !picks.isEmpty else { return nil }

        let items = await withTaskGroup(of: (Int, TVTopShelfCarouselItem?).self) { group in
            for (i, media) in picks.enumerated() { group.addTask { (i, await self.item(media)) } }
            var out: [(Int, TVTopShelfCarouselItem)] = []
            for await (i, item) in group { if let item { out.append((i, item)) } }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
        return items.isEmpty ? nil : TVTopShelfCarouselContent(style: .actions, items: items)
    }

    private func item(_ media: MediaItem) async -> TVTopShelfCarouselItem? {
        let m = media.underlyingMedia
        guard let backdrop = m.backdropPath else { return nil }
        let kind = media.isShow ? "tv" : "movie"
        guard let art = URL(string: "https://dionysus-server-py-production.up.railway.app/api/v1/image/shelf?backdrop_path=\(backdrop)&media_type=\(kind)&media_id=\(m.id)") else { return nil }

        let item = TVTopShelfCarouselItem(identifier: "\(kind)_\(m.id)")
        item.title = m.title
        item.summary = m.overview
        item.setImageURL(art, for: .screenScale1x)
        item.setImageURL(art, for: .screenScale2x)
        if let date = m.releaseDate.flatMap({ ISO8601DateFormatter.yearMonthDay.date(from: $0) }) { item.creationDate = date }

        if let open = URL(string: "dionysus://\(kind)/\(m.id)") { item.displayAction = TVTopShelfAction(url: open) }
        if let sources = URL(string: "dionysus://sources/\(kind)/\(m.id)") { item.playAction = TVTopShelfAction(url: sources) }
        return item
    }
}

private extension ISO8601DateFormatter {
    static let yearMonthDay: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withFullDate]; return f }()
}
