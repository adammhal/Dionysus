import SwiftUI
import UIKit
import AVKit

struct CachedAsyncImage<Content: View>: View {
    let url: URL?
    @ViewBuilder let content: (AsyncImagePhase) -> Content

    var body: some View {
        if let url = url, let image = ImageCache.shared.get(forKey: url) {
            content(.success(Image(uiImage: image)))
        } else {
            AsyncImage(url: url) { phase in
                ZStack {
                    content(phase)
                    if case .success(let image) = phase, let url = url {
                        CacheActionView(url: url, image: image)
                    }
                }
            }
        }
    }

    private struct CacheActionView: View {
        let url: URL
        let image: Image

        var body: some View {
            Color.clear.frame(width: 0, height: 0).onAppear {
                #if os(iOS)
                let renderer = ImageRenderer(content: image)
                if let uiImage = renderer.uiImage { ImageCache.shared.set(forKey: url, image: uiImage) }
                #endif
            }
        }
    }
}

class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSURL, UIImage>()
    private init() {}
    func get(forKey key: URL) -> UIImage? { cache.object(forKey: key as NSURL) }
    func set(forKey key: URL, image: UIImage) { cache.setObject(image, forKey: key as NSURL) }
}
