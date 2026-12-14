import SwiftUI

extension View {
    /// The tab bar shrinks while you scroll down and comes back when you scroll up (iOS 26 behaviour).
    func foldsChrome(_ state: AppState, home: Bool = false) -> some View {
        onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { old, new in
            if home { let s = new > 40; if s != state.homeScrolled { state.homeScrolled = s } }
            if new < 30 { if state.barMinimized { state.barMinimized = false }; return }
            if new - old > 6, !state.barMinimized { state.barMinimized = true }
            if old - new > 6, state.barMinimized { state.barMinimized = false }
        }
    }

    /// Remembers where a tapped poster sits so a finished Get can fly from it.
    func recordsFrame(_ source: String, in state: AppState, item: MediaItem? = nil) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { state.sourceFrames[source] = $0 }
            .simultaneousGesture(TapGesture().onEnded { if let item { state.lastSource[item.key] = source } })
    }
}

/// A poster that zooms into its detail page.
struct PosterCell: View {
    @EnvironmentObject var state: AppState
    let item: MediaItem
    let ns: Namespace.ID
    var width: CGFloat = 128
    var source: String = "p"
    @Environment(\.horizontalSizeClass) private var size
    private var w: CGFloat { size == .regular ? width * 1.05 : width }
    private var sid: String { "\(source)-\(item.key)" }
    var body: some View {
        RouteLink(Route(item: item, source: sid)) {
            VStack(alignment: .leading, spacing: 6) {
                CachedAsyncImage(url: tmdbURL(item.posterPath, "w342")) { phase in
                    if let img = phase.image { img.resizable().aspectRatio(contentMode: .fill) } else { Theme.tile }
                }
                .frame(width: w, height: w * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .matchedTransitionSource(id: sid, in: ns) { $0.clipShape(RoundedRectangle(cornerRadius: 8)) }
                .stageFocus()
                if size == .regular {
                    // Infuse captions every poster with its title and year
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Text(item.year).font(.system(size: 11)).foregroundStyle(Theme.ink3)
                    }
                    .frame(width: w, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
        .recordsFrame(sid, in: state, item: item)
    }
}

struct Shelf<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var pitch: CGFloat = 138
    @State private var index = 0
    @Environment(\.horizontalSizeClass) private var size
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 20, weight: .semibold)).padding(.horizontal, size == .regular ? 32 : 20)
            ScrollView(.horizontal) { LazyHStack(spacing: size == .regular ? 14 : 10) { content }.padding(.horizontal, size == .regular ? 32 : 20).padding(.top, 4).scrollTargetLayout() }
                .environment(\.stageFocusInset, size == .regular ? 32 : 20)
                .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
                // a selection tick each time the row moves one item along, like the old carousel
                .onScrollGeometryChange(for: Int.self) { Int(max(0, $0.contentOffset.x) / pitch) } action: { _, n in index = n }
                .sensoryFeedback(.selection, trigger: index)
        }
    }
}

/// Logo for a title, loaded once.
struct LogoImage: View {
    let item: MediaItem
    var maxWidth: CGFloat = 280
    var maxHeight: CGFloat = 104
    var alignment: Alignment = .center
    @State private var path: String?
    @State private var tried = false
    var body: some View {
        Group {
            if let path {
                CachedAsyncImage(url: tmdbURL(path, "w500")) { phase in
                    if let img = phase.image { img.resizable().aspectRatio(contentMode: .fit) } else { Color.clear }
                }
            } else if tried {
                Text(item.title).font(.system(size: 30, weight: .bold)).multilineTextAlignment(alignment == .leading ? .leading : .center)
            } else { Color.clear }
        }
        .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: alignment)
        .task(id: item.key) { path = await MediaDetailsService.shared.logo(for: item); tried = true }
    }
}

/// Artwork that fills a box without pushing the layout wider than the screen.
struct ArtFill: View {
    let url: URL?
    var height: CGFloat
    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                CachedAsyncImage(url: url) { p in
                    if let img = p.image { img.resizable().scaledToFill() } else { Theme.tile }
                }
            }
            .clipped()
    }
}


private struct SidePanelKey: EnvironmentKey { static let defaultValue = false }
private struct InPanelKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// iPad and Mac in landscape: titles open in a panel on the right instead of pushing.
    var sidePanelEnabled: Bool { get { self[SidePanelKey.self] } set { self[SidePanelKey.self] = newValue } }
    /// True inside that panel.
    var inSidePanel: Bool { get { self[InPanelKey.self] } set { self[InPanelKey.self] = newValue } }
}

/// Opens a title: a zoom push on iPhone and portrait iPad, the side panel on a wide iPad or Mac.
struct RouteLink<Label: View>: View {
    @EnvironmentObject var state: AppState
    @Environment(\.sidePanelEnabled) private var side
    @Environment(\.inSidePanel) private var inPanel
    let route: Route
    @ViewBuilder let label: Label
    init(_ route: Route, @ViewBuilder label: () -> Label) { self.route = route; self.label = label() }
    var body: some View {
        if side && !inPanel {
            Button { withAnimation(Theme.morph) { state.side = route } } label: { label }
                .sensoryFeedback(.impact(weight: .light), trigger: state.side?.source == route.source)
        } else {
            NavigationLink(value: route) { label }
        }
    }
}
