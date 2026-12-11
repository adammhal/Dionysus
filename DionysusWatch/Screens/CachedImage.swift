import SwiftUI
import UIKit

/// Posters and backdrops kept in memory, so a screen shows its art the moment it appears.
/// The voice command prefetches the art while the sources are still loading.
@MainActor
final class ImageStore {
    static let shared = ImageStore()
    private let cache = NSCache<NSURL, UIImage>()
    private var loading: [URL: Task<UIImage?, Never>] = [:]

    func cached(_ url: URL?) -> UIImage? { url.flatMap { cache.object(forKey: $0 as NSURL) } }

    func load(_ url: URL?) async -> UIImage? {
        guard let url else { return nil }
        if let hit = cached(url) { return hit }
        if let running = loading[url] { return await running.value }
        let task = Task<UIImage?, Never> {
            guard let (data, _) = try? await URLSession.shared.data(from: url), let img = UIImage(data: data) else { return nil }
            return img
        }
        loading[url] = task
        let img = await task.value
        loading[url] = nil
        if let img { cache.setObject(img, forKey: url as NSURL) }
        return img
    }

    func prefetch(_ urls: URL?...) { for u in urls { Task { _ = await load(u) } } }
}

/// The watch's sizes: small, because the screen is.
enum WatchArt {
    static func poster(_ item: MediaItem) -> URL? { tmdbURL(item.underlyingMedia.posterPath, "w342") }
    static func backdrop(_ item: MediaItem) -> URL? { tmdbURL(item.underlyingMedia.backdropPath ?? item.underlyingMedia.posterPath, item.underlyingMedia.backdropPath == nil ? "w342" : "w780") }
}

struct CachedImage<Placeholder: View>: View {
    let url: URL?
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var image: UIImage?

    init(url: URL?, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url; self.placeholder = placeholder
        _image = State(initialValue: ImageStore.shared.cached(url))
    }

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) } else { placeholder() }
        }
        .task(id: url) {
            guard image == nil else { return }
            let img = await ImageStore.shared.load(url)
            withAnimation(.easeOut(duration: 0.2)) { image = img }
        }
    }
}
