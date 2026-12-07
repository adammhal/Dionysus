import SwiftUI

/// The shell: Apple's own tab bar (Liquid Glass, the separate search tab, minimizes on scroll), the splash and the brand.
struct RootView: View {
    @EnvironmentObject var state: AppState
    @State private var splash = true
    @State private var markDocked = false
    @State private var splashFading = false
    @State private var lettersIn = false
    @State private var query = ""
    @Environment(\.horizontalSizeClass) private var outerSize
    #if DEBUG
    private let debugWide = ProcessInfo.processInfo.arguments.contains("-forceWide")
    #else
    private let debugWide = false
    #endif

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                let wide = outerSize == .regular && ((geo.size.width > geo.size.height && geo.size.width >= 1000) || debugWide)
                HStack(spacing: 0) {
                TabView(selection: $state.tab) {
                    Tab("Home", systemImage: "house.fill", value: AppTab.home) { HomeScreen().environment(\.horizontalSizeClass, outerSize) }
                    Tab("Library", systemImage: "rectangle.stack.fill", value: AppTab.library) { LibraryScreen().environment(\.horizontalSizeClass, outerSize) }
                    Tab("Settings", systemImage: "gearshape.fill", value: AppTab.settings) { SettingsScreen().environment(\.horizontalSizeClass, outerSize) }
                    Tab(value: AppTab.search, role: .search) { SearchScreen(query: $query).environment(\.horizontalSizeClass, outerSize) }
                }
                .tabBarMinimizeBehavior(outerSize == .regular ? .never : .onScrollDown)  // iPad: the bar is far from the content, so it stays put
                // iPad: ask the system tab bar for its compact (iPhone) form, so it sits at the bottom with the native
                // Liquid Glass drag, the way Infuse does it. Each tab gets the real size class back above.
                .environment(\.horizontalSizeClass, .compact)
                .environment(\.sidePanelEnabled, wide)
                if wide, let route = state.side {
                    SidePanel(route: route)
                        .frame(width: geo.size.width * 0.4)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                        .id(route.source)
                }
                }
                .animation(Theme.morph, value: state.side?.source)
                .onChange(of: wide) { _, w in if !w { state.side = nil } }
                .tint(Theme.wine)
                .sensoryFeedback(.selection, trigger: state.tab)
                .sensoryFeedback(.success, trigger: state.libraryPulse)

                BrandView(splash: !splashFading, lettersIn: lettersIn, top: topInset + 4)
                if splash { splashView(geo) }
            }
            .onAppear { measureBar(geo) }
            .onChange(of: geo.size) { _, _ in measureBar(geo) }
        }
        .ignoresSafeArea()
        .overlay { PanelHost() }
        .task {
            // 1. the grape and its ivy draw in, centred. 2. the grape moves to the top left over the splash.
            // 3. the splash fades and Home shows. 4. the name slides out from under the grape.
            try? await Task.sleep(for: .milliseconds(1100))
            withAnimation(.timingCurve(0.4, 0, 0.1, 1, duration: 0.64)) { markDocked = true }
            try? await Task.sleep(for: .milliseconds(680))
            withAnimation(.easeOut(duration: 0.38)) { splashFading = true }
            try? await Task.sleep(for: .milliseconds(400))
            splash = false
            lettersIn = true
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-settings") { state.tab = .settings }
            #endif
        }
    }

    /// Where the brand mark sits: 20 pt in, just under the status bar.
    private func dockPoint(_ geo: GeometryProxy) -> CGPoint { CGPoint(x: 20 + 15, y: topInset + 4 + 15) }
    /// The window's top safe area (the reader ignores the safe area, so read it from the window).
    private var topInset: CGFloat { (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets.top ?? 59 }

    /// The system bar gives no frame, so the fly aims at the Library tab's usual place.
    private func measureBar(_ geo: GeometryProxy) {
        state.libraryTabFrame = libraryTabEstimate(geo)
        let g = geo.frame(in: .global), y = g.maxY - geo.safeAreaInsets.bottom - 46
        // iPad's bar never minimizes, so its "minimized" target is just the Library tab.
        state.barLeftFrame = outerSize == .regular ? state.libraryTabFrame : CGRect(x: g.minX + 22, y: y, width: 44, height: 44)
        state.barRightFrame = CGRect(x: g.maxX - 22 - 44, y: y, width: 44, height: 44)
    }

    private func libraryTabEstimate(_ geo: GeometryProxy) -> CGRect {
        let g = geo.frame(in: .global), w = g.width - 32 - 62 - 12
        return CGRect(x: g.minX + 16 + w / 2 - 22, y: g.maxY - geo.safeAreaInsets.bottom - 46, width: 44, height: 44)
    }

    private func splashView(_ geo: GeometryProxy) -> some View {
        let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
        let dock = dockPoint(geo)
        return ZStack {
            Color(red: 10 / 255, green: 4 / 255, blue: 8 / 255).ignoresSafeArea()
                .opacity(splashFading ? 0 : 1)
            IvyTendril().frame(width: 300, height: 360).position(center)
                .opacity(markDocked ? 0 : 1).animation(.easeOut(duration: 0.25), value: markDocked)
            // once docked, the brand's own grape takes over at the same spot, so this one leaves with the splash
            GrapeMark().frame(width: 112, height: 112)
                .opacity(splashFading ? 0 : 1)
                .scaleEffect(markDocked ? 30 / 112 : 1)
                .position(markDocked ? dock : center)
        }
        .allowsHitTesting(!splashFading)
    }
}

/// An ivy tendril that draws in on the splash.
struct IvyTendril: View {
    @State private var drawn = false
    var body: some View {
        ZStack {
            Path { p in
                p.move(to: CGPoint(x: 20, y: 340))
                p.addCurve(to: CGPoint(x: 130, y: 220), control1: CGPoint(x: 80, y: 300), control2: CGPoint(x: 70, y: 240))
                p.addCurve(to: CGPoint(x: 250, y: 90), control1: CGPoint(x: 230, y: 180), control2: CGPoint(x: 270, y: 140))
                p.addCurve(to: CGPoint(x: 180, y: 20), control1: CGPoint(x: 240, y: 40), control2: CGPoint(x: 200, y: 20))
            }
            .trim(from: 0, to: drawn ? 1 : 0)
            .stroke(Color(red: 63 / 255, green: 143 / 255, blue: 52 / 255), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            ForEach(Array([CGPoint(x: 70, y: 275), CGPoint(x: 205, y: 165), CGPoint(x: 252, y: 70)].enumerated()), id: \.offset) { i, pt in
                Ellipse().fill(Color(red: 63 / 255, green: 143 / 255, blue: 52 / 255)).frame(width: 18, height: 10)
                    .rotationEffect(.degrees(Double(-30 + i * 40))).position(pt)
                    .scaleEffect(drawn ? 1 : 0.3).opacity(drawn ? 1 : 0)
                    .animation(Theme.enter.delay(0.35 + Double(i) * 0.14), value: drawn)
            }
        }
        .onAppear { withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.7).delay(0.15)) { drawn = true } }
    }
}

/// The poster that flies from where it sat on Home into the Library tab, on a short arc.
struct FlightView: View {
    @EnvironmentObject var state: AppState
    let flight: AppState.Flight
    @State private var t: CGFloat = 0
    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            CachedAsyncImage(url: flight.image) { phase in
                if let img = phase.image { img.resizable().aspectRatio(contentMode: .fill) } else { Theme.tile }
            }
            .modifier(FlyPath(t: t, from: flight.from.offsetBy(dx: -origin.x, dy: -origin.y), to: flight.to.offsetBy(dx: -origin.x, dy: -origin.y)))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.timingCurve(0.3, 0, 0.6, 1, duration: 0.62)) { t = 1 } completion: {
                state.libraryPulse += 1
                state.flight = nil
            }
        }
    }
}

struct FlyPath: ViewModifier, Animatable {
    var t: CGFloat
    let from: CGRect
    let to: CGRect
    var animatableData: CGFloat { get { t } set { t = newValue } }
    func body(content: Content) -> some View {
        let w = min(from.width, 160), h = w * (from.height / max(from.width, 1))
        let x = from.midX + (to.midX - from.midX) * t
        let y = from.midY + (to.midY - from.midY) * t * t - sin(.pi * t) * 60
        let s = 1 - (1 - max(0.12, 28 / w)) * t * t
        return content
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 10 + 20 * t))
            .scaleEffect(s)
            .opacity(t > 0.92 ? Double((1 - t) / 0.08) : 1)
            .position(x: x, y: y)
    }
}

/// Hosts the sources panel and the flight above everything, observing the app state directly.
struct PanelHost: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        ZStack {
            if let s = state.sources { SourcesPanel(request: s).id(s.id) }
            if let w = state.whereToWatch {
                GrowPanel(from: w.from, fromColor: Color.white.opacity(0.14), fromRadius: w.from.height / 2, fromLabel: AnyView(Image(systemName: "tv.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.ink).frame(maxHeight: .infinity)), size: CGSize(width: 340, height: 420), close: { state.whereToWatch = nil }) { close in
                    WhereToWatchCard(providers: w.providers, close: close)
                }
                .id(w.id)
            }
            if let f = state.flight { FlightView(flight: f).id(f.id) }
        }
    }
}

/// The grape and the name, top left. Its own view so it follows the scroll state directly.
/// Both hide together once Home scrolls away from the very top.
struct BrandView: View {
    @EnvironmentObject var state: AppState
    let splash: Bool
    let lettersIn: Bool
    let top: CGFloat
    private var visible: Bool { !splash && state.tab == .home && !state.homeScrolled && state.homePath.isEmpty }
    var body: some View {
        HStack(spacing: 8) {
            GrapeMark().frame(width: 30, height: 30)
            HStack(spacing: 0) {
                ForEach(Array("Dionysus".enumerated()), id: \.offset) { i, ch in
                    Text(String(ch)).font(.brand)
                        .offset(x: lettersIn ? 0 : -CGFloat(i * 12 + 18))
                        .opacity(lettersIn ? 1 : 0)
                        .animation(.timingCurve(0.2, 0, 0, 1, duration: 0.52).delay(Double(i) * 0.045), value: lettersIn)
                }
            }
            .clipped()
            .sensoryFeedback(.selection, trigger: lettersIn)
        }
        .shadow(color: .black.opacity(0.4), radius: 8)
        .padding(.leading, 20).padding(.top, top)
        .opacity(visible ? 1 : 0)
        .offset(y: state.homeScrolled ? -8 : 0)
        .animation(Theme.standard, value: visible)
        .allowsHitTesting(false)
    }
}

/// The right-hand panel: a title's page, sized for the panel, with its own close button.
struct SidePanel: View {
    @EnvironmentObject var state: AppState
    let route: Route
    var body: some View {
        NavigationStack {
            DetailScreen(item: route.item)
                .environment(\.horizontalSizeClass, .compact)
                .environment(\.inSidePanel, true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(Theme.hair))
        .padding(.vertical, 12).padding(.trailing, 12).padding(.leading, 4)
        .background(Theme.page)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { state.sideFrame = $0 }
        .onDisappear { state.sideFrame = nil }
    }
}
