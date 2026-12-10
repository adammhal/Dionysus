import SwiftUI

/// A show: its poster in the dark, one big season number. The Crown turns it; "All" is the whole series.
struct ShowView: View {
    let item: MediaItem
    @State private var seasons: [SeasonSummary] = []
    @State private var crown = 1.0
    @State private var index = 1

    /// 0 is the whole series, then each season.
    private var options: [Int?] { [nil] + seasons.filter { $0.seasonNumber > 0 }.map { Optional($0.seasonNumber) } }
    private var current: Int? { options.indices.contains(index) ? options[index] : nil }
    private var episodes: Int? { current.flatMap { n in seasons.first { $0.seasonNumber == n }?.episodeCount } }

    var body: some View {
        ZStack {
            EllipticalGradient(colors: [.clear, .black.opacity(0.88)], center: UnitPoint(x: 0.5, y: 0.58), startRadiusFraction: 0.1, endRadiusFraction: 0.8)
                .ignoresSafeArea()
            StagePool(strength: 0.7).frame(width: 220, height: 150).offset(y: 6)
            VStack(spacing: 4) {
                Spacer(minLength: 0)
                Text(current.map { "\($0)" } ?? "All")
                    .font(.system(size: current == nil ? 46 : 64, weight: .light))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText(value: Double(index)))
                    .id(current == nil)
                Text(current == nil ? "WHOLE SERIES" : "SEASON").font(.system(size: 11, weight: .semibold)).tracking(3.4).foregroundStyle(Theme.ink2)
                if let episodes { Text("\(episodes) episodes").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.ink3).padding(.top, 2) }
                Spacer(minLength: 0)
                NavigationLink(value: WatchRoute.sources(SourcePick(item: item, season: current, wholeSeries: current == nil))) {
                    Text("Sources").font(.system(size: 15, weight: .bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 40).background(Theme.ink, in: Capsule())
                }
                .buttonStyle(.plain)
                .handGestureShortcut(.primaryAction)
                .padding(.horizontal, 12).padding(.bottom, 2)
            }
            // where the Crown is in the list
            if options.count > 1 {
                GeometryReader { g in
                    let h = g.size.height * 0.4, step = h / Double(max(options.count - 1, 1))
                    Capsule().fill(Color.white.opacity(0.16)).frame(width: 4, height: h)
                        .overlay(alignment: .top) {
                            Capsule().fill(Theme.lamp).frame(width: 4, height: max(10, step)).shadow(color: Theme.lamp.opacity(0.6), radius: 4)
                                .offset(y: min(h - max(10, step), step * Double(index)))
                        }
                        .position(x: g.size.width - 6, y: g.size.height * 0.42)
                }
                .allowsHitTesting(false)
            }
        }
        .background {
            Color.black.overlay {
                CachedImage(url: WatchArt.poster(item)) { Color.black }
                    .brightness(-0.38)
            }
            .clipped().ignoresSafeArea()
        }
        .navigationTitle(item.title)
        .focusable()
        .digitalCrownRotation($crown, from: 0, through: Double(max(options.count - 1, 0)), by: 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { _, v in
            let i = Int(v.rounded())
            if i != index { withAnimation(Theme.standard) { index = i } }
        }
        .task {
            guard seasons.isEmpty, let d = try? await APIService.shared.fetchTVShowDetails(id: item.id) else { return }
            seasons = d.seasons
            crown = options.count > 1 ? 1 : 0
            index = Int(crown)
        }
    }
}

/// A season was asked for without an episode: the Crown picks one. "All" (the whole season) comes first,
/// so a tap or a double tap goes straight on; its sources are already loading.
struct EpisodeView: View {
    let item: MediaItem
    let season: Int
    @State var count: Int?
    @State private var crown = 0.0
    @State private var index = 0

    init(item: MediaItem, season: Int, count: Int?) { self.item = item; self.season = season; _count = State(initialValue: count) }

    private var current: Int? { index == 0 ? nil : index }

    var body: some View {
        ZStack {
            EllipticalGradient(colors: [.clear, .black.opacity(0.88)], center: UnitPoint(x: 0.5, y: 0.58), startRadiusFraction: 0.1, endRadiusFraction: 0.8)
                .ignoresSafeArea()
            StagePool(strength: 0.7).frame(width: 220, height: 150).offset(y: 6)
            VStack(spacing: 4) {
                Spacer(minLength: 0)
                Text(current.map { "\($0)" } ?? "All")
                    .font(.system(size: current == nil ? 46 : 64, weight: .light))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText(value: Double(index)))
                    .id(current == nil)
                Text(current == nil ? "SEASON \(season)" : "EPISODE").font(.system(size: 11, weight: .semibold)).tracking(3.4).foregroundStyle(Theme.ink2)
                if current == nil, let count { Text("\(count) episodes").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.ink3).padding(.top, 2) }
                Spacer(minLength: 0)
                NavigationLink(value: WatchRoute.sources(SourcePick(item: item, season: season, episode: current))) {
                    Text("Sources").font(.system(size: 15, weight: .bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 40).background(Theme.ink, in: Capsule())
                }
                .buttonStyle(.plain)
                .handGestureShortcut(.primaryAction)
                .padding(.horizontal, 12).padding(.bottom, 2)
            }
        }
        .background {
            Color.black.overlay {
                CachedImage(url: WatchArt.poster(item)) { Color.black }.brightness(-0.38)
            }
            .clipped().ignoresSafeArea()
        }
        .navigationTitle(item.title)
        .focusable()
        .digitalCrownRotation($crown, from: 0, through: Double(count ?? 1), by: 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { _, v in
            let i = Int(v.rounded())
            if i != index { withAnimation(Theme.standard) { index = i } }
        }
        .task {
            guard count == nil, let d = try? await APIService.shared.fetchTVShowDetails(id: item.id) else { return }
            count = d.seasons.first { $0.seasonNumber == season }?.episodeCount
        }
    }
}
