import SwiftUI
import UIKit

// Theatre on the TV: the room is dark, the title's own art is the set, and focus is the spotlight.
// A focused thing lifts and is lit from below by the warm lamp; everything else waits in the dark.

enum TV {
    /// The overscan-safe margin every screen lines up on.
    static let margin: CGFloat = 96
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.86)
}

/// Images already loaded, kept in memory so a view built again draws them on its first frame.
enum ArtMemo {
    /// Decoded and ready to draw (prepared off the main thread), kept by cost so a few hundred posters fit.
    static let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>(); c.countLimit = 600; c.totalCostLimit = 320 * 1024 * 1024; return c
    }()
    /// Downloaded bytes on disk, kept across launches (Adam, 2026-12-13: art fetched once is never fetched again).
    private static let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("art", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static func file(_ url: URL) -> URL {
        dir.appendingPathComponent(url.path.replacingOccurrences(of: "/", with: "_"))
    }
    /// A picture ready to draw: memory, then disk, then the network (three tries, the last at a smaller size).
    /// Decoding happens here, in the background, never while a card is drawn.
    static func load(_ url: URL) async -> UIImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        let f = file(url)
        var data = try? Data(contentsOf: f)
        if data == nil {
            let smaller = URL(string: url.absoluteString.replacingOccurrences(of: "/w500/", with: "/w342/").replacingOccurrences(of: "/original/", with: "/w1280/"))
            for (i, u) in [url, url, smaller ?? url].enumerated() {
                if i > 0 { try? await Task.sleep(for: .milliseconds(600 * i)) }
                if Task.isCancelled { return nil }
                if let (d, resp) = try? await URLSession.shared.data(from: u), (resp as? HTTPURLResponse)?.statusCode == 200 { data = d; break }
            }
            if let data { try? data.write(to: f, options: .atomic) }
        }
        guard let data else { return nil }
        let ui = await Task.detached(priority: .utility) { UIImage(data: data)?.preparingForDisplay() }.value
        // a broken file on disk (a write cut short) would fail forever: drop it so the next ask fetches it again
        if ui == nil { try? FileManager.default.removeItem(at: f) }
        if let ui { cache.setObject(ui, forKey: url as NSURL, cost: Int(ui.size.width * ui.size.height * ui.scale * ui.scale * 4)) }
        return ui
    }
    /// Fetches a batch quietly in the background, a few at a time (Home's rows, nearest first).
    static func warm(_ urls: [URL]) {
        Task.detached(priority: .utility) {
            await withTaskGroup(of: Void.self) { g in
                var it = urls.makeIterator(), running = 0
                while let u = it.next() {
                    if running >= 4 { await g.next(); running -= 1 }
                    g.addTask { _ = await ArtMemo.load(u) }; running += 1
                }
            }
        }
    }
}

/// Remote art that fades in once it has loaded. Art loaded before appears at once, with no fade: a lifted still,
/// a card built again or a row coming back never blinks.
struct Art: View {
    let url: URL?
    @State private var image: UIImage?
    @State private var shown: URL?
    /// Off while its row is still far from the screen (Home builds every row of its first pass, so holding Down
    /// always has a row to move to); the download starts once it is near.
    @Environment(\.artNear) private var near

    var body: some View {
        let memo = url.flatMap { ArtMemo.cache.object(forKey: $0 as NSURL) }
        ZStack {
            if let ui = memo ?? (shown == url ? image : nil) {
                Image(uiImage: ui).resizable().scaledToFill().transition(.opacity)
            } else {
                Color.clear
            }
        }
        .task(id: near ? url : nil) {
            guard near, let url, ArtMemo.cache.object(forKey: url as NSURL) == nil else { return }
            // a picture must always arrive: while it is on screen it keeps asking, a little slower each time
            // (Avengers: Doomsday's poster failed once and never came back, 2026-12-14)
            for wait in [0, 1.5, 3, 6, 10, 20] {
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                if let ui = await ArtMemo.load(url) { withAnimation(.easeOut(duration: 0.3)) { image = ui; shown = url }; return }
            }
            return
            // a picture must always arrive (Home Alone's never did: one failed request, never asked again): three
            // tries, the last at a smaller size
            let smaller = URL(string: url.absoluteString.replacingOccurrences(of: "/w500/", with: "/w342/").replacingOccurrences(of: "/original/", with: "/w1280/"))
            for (i, u) in [url, url, smaller ?? url].enumerated() {
                if i > 0 { try? await Task.sleep(for: .milliseconds(600 * i)) }
                guard !Task.isCancelled else { return }
                if let (data, resp) = try? await URLSession.shared.data(from: u), (resp as? HTTPURLResponse)?.statusCode == 200, let ui = UIImage(data: data) {
                    ArtMemo.cache.setObject(ui, forKey: url as NSURL)
                    withAnimation(.easeOut(duration: 0.45)) { image = ui; shown = url }
                    return
                }
            }
        }
    }
}

/// The set: the title's backdrop over the whole screen, darkened toward the text and the floor,
/// with the lamp pooled where the title stands. It cross-fades when the title changes.
struct HouseBackdrop: View {
    let item: MediaItem?
    /// 0 is the full set; 1 is the house lights down (shelves scrolled into view).
    var dim: Double = 0

    var body: some View {
        GeometryReader { g in
            ZStack {
                Theme.page
                if let item {
                    Art(url: tmdbURL(item.backdropPath ?? item.posterPath, "original"))
                        .frame(width: g.size.width, height: g.size.height).clipped()
                        .id(item.key)
                        .transition(.opacity)
                }
                // toward the text on the left, and down to the floor
                LinearGradient(stops: [.init(color: Theme.page.opacity(0.92), location: 0), .init(color: Theme.page.opacity(0.5), location: 0.4),
                                       .init(color: .clear, location: 0.75)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: Theme.page.opacity(0.72), location: 0.7),
                                       .init(color: Theme.page, location: 1)], startPoint: .top, endPoint: .bottom)
                StagePool(strength: 0.9).frame(width: 1300, height: 760).offset(x: -560, y: 170)
                Theme.page.opacity(0.62 * dim)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .animation(.smooth(duration: 0.6), value: item?.key)
        .animation(.smooth(duration: 0.4), value: dim)
        .ignoresSafeArea()
    }
}

/// The title's logo when it has one, its name in big type otherwise.
struct TitleMark: View {
    let item: MediaItem
    var maxWidth: CGFloat = 760
    var maxHeight: CGFloat = 220
    /// The logo, decoded off the main thread (ArtMemo). AsyncImage decoded the full PNG on the main thread the
    /// first time it drew, a 140 ms stall in the middle of Form's opening (2026-12-14).
    @State private var logo: UIImage?
    @State private var looked = false
    @Environment(\.formTop) private var formTop

    var body: some View {
        Group {
            if let logo {
                Image(uiImage: logo).resizable().scaledToFit()
                    // Form's dots land exactly where this is drawn
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if formTop { FormState.shared.logoRect = $0 } }
                    .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: .bottomLeading)
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
            } else {
                // v1.7 item 8: no logo (or one that fails) leaves the title in words, never an empty slot
                name.opacity(looked ? 1 : 0)
            }
        }
        .frame(maxWidth: maxWidth, minHeight: 120, alignment: .bottomLeading)
        .task(id: item.key) {
            let extras = await MediaDetailsService.shared.extras(for: item)
            let url = extras.logoPath.flatMap { tmdbURL($0, "w780") }
            let img: UIImage? = if let url { await ArtMemo.load(url) } else { nil }
            var t = Transaction(); t.disablesAnimations = logo != nil
            withTransaction(t) { logo = img; looked = true }
        }
    }

    private var name: some View {
        Text(item.title).font(.system(size: 84, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(2).minimumScaleFactor(0.6)
    }
}

/// A card that is lit when focused: it lifts, brightens, and casts warm light on the floor under it.
/// `onFocus` lets a shelf tell the set which title is in the spotlight.
struct LitCardStyle: ButtonStyle {
    var radius: CGFloat = 18
    /// How far it grows in focus: posters 8%, wide rows less.
    var lift: CGFloat = 1.08
    var onFocus: (Bool) -> Void = { _ in }

    func makeBody(configuration: Configuration) -> some View {
        LitBody(configuration: configuration, radius: radius, lift: lift, onFocus: onFocus)
    }

    private struct LitBody: View {
        let configuration: ButtonStyleConfiguration
        let radius: CGFloat
        let lift: CGFloat
        let onFocus: (Bool) -> Void
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .clipShape(RoundedRectangle(cornerRadius: focused ? radius + 12 : radius, style: .continuous))
                .brightness(focused ? 0 : -0.14)
                .shadow(color: .black.opacity(focused ? 0.5 : 0.2), radius: focused ? 30 : 8, y: focused ? 24 : 4)
                .scaleEffect(configuration.isPressed ? 1 + (lift - 1) / 3 : (focused ? lift : 1))
                .animation(TV.spring, value: focused)
                .animation(.smooth(duration: 0.12), value: configuration.isPressed)
                .onChange(of: focused) { _, f in onFocus(f) }
        }
    }
}

/// Actions on the older screens, brought to v1.3: rounded glass, white with a dark label when focused. No wine.
struct ActionStyle: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View { ActionBody(configuration: configuration, primary: primary) }

    private struct ActionBody: View {
        let configuration: ButtonStyleConfiguration
        let primary: Bool
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .font(.system(size: 29, weight: .semibold))
                .foregroundStyle(focused ? Color.black : Theme.ink)
                .padding(.horizontal, 46).frame(height: 76)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
                    if focused { shape.fill(Color.white.opacity(0.95)) }
                    else { shape.fill(.ultraThinMaterial).overlay(shape.fill(Color.white.opacity(primary ? 0.14 : 0.06))) }
                }
                .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 18, y: 12)
                .scaleEffect(configuration.isPressed ? 0.98 : (focused ? 1.06 : 1))
                .animation(TV.spring, value: focused)
        }
    }
}

/// A poster, 2:3.
struct PosterCard: View {
    let item: MediaItem
    var width: CGFloat = 248
    var body: some View {
        Art(url: tmdbURL(item.posterPath, "w500"))
            .frame(width: width, height: width * 1.5)
            .background {
                ZStack { Theme.tile; Text(item.title).font(.system(size: 22, weight: .medium)).foregroundStyle(Theme.ink3).padding(16) }
            }
    }
}

/// A poster on a shelf. Its name shows only while it is in the spotlight, so a shelf reads as art, not a list.
struct ShelfPoster: View {
    let item: MediaItem
    var width: CGFloat = 248
    var onFocus: (MediaItem) -> Void = { _ in }
    @State private var lit = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            NavigationLink(value: item) { PosterCard(item: item, width: width) }
                .buttonStyle(LitCardStyle(onFocus: { f in lit = f; if f { onFocus(item) } }))
            Text(item.title).font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                .frame(width: width, alignment: .leading)
                .opacity(lit ? 1 : 0).offset(y: lit ? 6 : 0)
                .animation(TV.spring, value: lit)
        }
    }
}

/// A shelf heading.
struct ShelfTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 32, weight: .bold)).foregroundStyle(Theme.ink.opacity(0.92))
            .padding(.leading, TV.margin)
    }
}

/// A horizontal shelf of posters.
struct Shelf: View {
    let title: String
    let items: [MediaItem]
    var onFocus: (MediaItem) -> Void = { _ in }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ShelfTitle(text: title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 44) {
                    ForEach(items) { item in ShelfPoster(item: item, onFocus: onFocus) }
                }
                .padding(.horizontal, TV.margin).padding(.top, 30).padding(.bottom, 6)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

/// Shared error surface: the same Problem card the phone uses, at TV size.
struct ErrorBanner: View {
    let error: Error
    var body: some View {
        ProblemCard(problem: Problem(error)).scaleEffect(1.5, anchor: .leading).frame(maxWidth: 700, alignment: .leading)
            .padding(.horizontal, TV.margin)
    }
}

/// A quality, a format, a size: small facts as quiet chips. Solid for the one that matters most.
struct TVChip: View {
    let text: String
    var solid = false
    var body: some View {
        Text(text).font(.system(size: 21, weight: .bold)).tracking(0.6)
            .foregroundStyle(solid ? Color.black : Theme.ink2)
            .padding(.horizontal, 14).frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 9).fill(solid ? Theme.ink : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.ink2.opacity(solid ? 0 : 0.5), lineWidth: 1.5))
    }
}

extension MediaItem {
    /// The year, the rating and the kind, for a header.
    var meta: String {
        var parts: [String] = []
        if !year.isEmpty { parts.append(year) }
        if vote > 0 { parts.append(String(format: "★ %.1f", vote)) }
        parts.append(isShow ? "Series" : "Movie")
        return parts.joined(separator: "   ·   ")
    }
}

/// The TV's answer to the watch orb: soft pools of lamp light drifting in the dark.
/// Waiting, they move slowly; searching, they quicken, gather toward the middle and brighten.
struct LampDrift: View {
    var searching = false

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate * (searching ? 0.55 : 0.16)
            let pull = searching ? 0.45 : 1.0
            ZStack {
                StagePool(strength: searching ? 1.1 : 0.75).frame(width: 1100, height: 700)
                    .offset(x: 420 * pull * cos(t * 0.9), y: 150 * pull * sin(t * 1.3))
                StagePool(strength: searching ? 0.9 : 0.55).frame(width: 900, height: 600)
                    .offset(x: -460 * pull * cos(t * 0.7 + 2), y: 170 * pull * sin(t * 1.1 + 1))
                StagePool(strength: searching ? 0.8 : 0.45).frame(width: 760, height: 520)
                    .offset(x: 260 * pull * sin(t * 1.2 + 4), y: -210 * pull * cos(t * 0.8 + 3))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(.easeInOut(duration: 1.2), value: searching)
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}


private struct ArtNearKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues { var artNear: Bool { get { self[ArtNearKey.self] } set { self[ArtNearKey.self] = newValue } } }
