import SwiftUI

/// More than one title has that name: one poster per page, the Crown turns them, tap or double tap picks.
struct ChooseView: View {
    let items: [MediaItem]
    @Environment(WatchState.self) private var state
    @State private var page: Int? = 0

    var body: some View {
        TabView(selection: $page) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                Button { state.chose(item) } label: {
                    VStack(spacing: 8) {
                        CachedImage(url: WatchArt.poster(item)) { Theme.tile }
                            .frame(width: 92, height: 138)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
                        Text(item.title).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.center)
                        Text([item.isShow ? "Show" : "Movie", item.year].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.lamp)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.plain)
                .handGestureShortcut(.primaryAction, isEnabled: page == i)
                .tag(Optional(i))
            }
        }
        .tabViewStyle(.verticalPage)
        .background {
            Color.black.overlay {
                if let i = page, items.indices.contains(i) {
                    CachedImage(url: WatchArt.backdrop(items[i])) { Color.black }
                        .blur(radius: 8).brightness(-0.5).saturation(0.8).scaleEffect(1.15)
                        .id(i).transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.4), value: page)
            .clipped().ignoresSafeArea()
        }
        .navigationTitle("Which one?")
    }
}
