import SwiftUI

/// Sources, best first, one per screen. The Crown pages through them. Get fills the whole watch with wine.
struct SourcesView: View {
    let pick: SourcePick
    @State private var torrents: [Torrent] = []
    @State private var owned: Set<String> = []
    @State private var loading = true
    @State private var loadProblem: Problem?
    @State private var page: String?
    @State private var smart: SmartPick?
    @State private var choosing = false
    @State private var blocked: Set<String> = []
    @State private var notice: String?
    /// Built once when the data changes, never per swipe: filtering and sorting run regexes over every name.
    @State private var rows: [Torrent] = []
    @State private var labels: [String: SourcePage.Suggestion] = [:]

    /// The best 24, the smart pick first, then its backup when it isn't sure.
    private func rebuild() {
        let keyed = ReleaseMatcher.filter(torrents.filter { $0.magnet != nil && !blocked.contains($0.id) }, season: pick.season, episode: pick.episode)
            .map { ($0, key($0)) }
        let sorted = keyed.sorted { $0.1 > $1.1 }.map(\.0)
        let lead = [smart?.pickId, smart?.sure == true ? nil : smart?.backupId].compactMap { $0 }
            .filter { id in sorted.contains { $0.id == id } }
        rows = Array((lead.compactMap { id in sorted.first { $0.id == id } } + sorted.filter { !lead.contains($0.id) }).prefix(24))
        var l: [String: SourcePage.Suggestion] = [:]
        if let smart, let first = lead.first {
            l[first] = .init(reason: first == smart.pickId ? smart.reason : "The next best match", second: false)
            if lead.count > 1 { l[lead[1]] = .init(reason: "", second: true) }
        }
        labels = l
    }
    private func key(_ t: Torrent) -> (Int, Int, Int, Int) {
        let pack = pick.wholeSeries && isPack(t.name) ? 1 : 0
        return (pack, t.rdCached == true ? 1 : 0, rank(t.quality), Int(t.seeders ?? "") ?? 0)
    }
    private func rank(_ q: String?) -> Int { ["2160p": 4, "1080p": 3, "720p": 2, "480p": 1][q ?? ""] ?? 0 }
    private func isPack(_ name: String) -> Bool {
        name.range(of: "complete|collection|s\\d{2}\\s?-\\s?s?\\d{2}|seasons? ?1 ?-|all seasons", options: [.regularExpression, .caseInsensitive]) != nil
    }

    var body: some View {
        Group {
            if loading || choosing {
                SourceSkeleton(choosing: choosing).transition(.opacity)
            } else if rows.isEmpty {
                VStack(spacing: 10) {
                    if let loadProblem { ProblemCard(problem: loadProblem, compact: true) }
                    Button { Task { await load(force: true) } } label: { Image(systemName: "arrow.clockwise").font(.system(size: 20, weight: .semibold)).frame(width: 52, height: 52) }
                        .buttonStyle(.glass).accessibilityLabel("Search again")
                }
                .padding(.horizontal, 8)
            } else {
                TabView(selection: $page) {
                    ForEach(rows) { t in
                        SourcePage(pick: pick, torrent: t, owned: t.infoHash.map { owned.contains($0.lowercased()) } == true,
                                   suggestion: labels[t.id], onOthers: { next(after: t) }, onBlocked: { skipBlocked(t) })
                            .environment(\.isCurrentSource, current == t.id)
                            .tag(Optional(t.id))
                    }
                }
                .tabViewStyle(.verticalPage)
            }
        }
        .overlay(alignment: .top) {
            if let notice {
                Text(notice).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10).frame(height: 26).glassEffect(.regular, in: Capsule())
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .background { backdrop }
        .onChange(of: torrents) { rebuild() }
        .onChange(of: smart) { rebuild() }
        .onChange(of: blocked) { rebuild() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Haptic.tap(); Task { await load(force: true) } } label: { Image(systemName: "arrow.clockwise").foregroundStyle(Theme.ink) }
                    .tint(Color.white.opacity(0.14))
                    .disabled(loading || choosing)
                    .accessibilityLabel("Search again")
            }
        }
        .navigationTitle(title)
        .task { await load(force: false) }
    }

    /// The title's own art, deep in the dark, behind every page.
    private var backdrop: some View {
        // the title's backdrop, blurred; laid over a full-screen black so it always covers every edge
        Color.black
            .overlay {
                CachedImage(url: WatchArt.backdrop(pick.item)) { Color.black }
                    .blur(radius: 6).brightness(-0.42).saturation(0.8).scaleEffect(1.15)
                    .drawingGroup()
            }
            .overlay { StagePool(strength: 0.8).frame(width: 240, height: 180).offset(x: -60, y: -50) }
            .clipped()
        .ignoresSafeArea()
    }

    private var current: String? { page ?? rows.first?.id }

    private func next(after t: Torrent) {
        guard let i = rows.firstIndex(where: { $0.id == t.id }), i + 1 < rows.count else { return }
        withAnimation(Theme.standard) { page = rows[i + 1].id }
        Haptic.tap()
    }

    private var title: String {
        if let s = pick.season, let e = pick.episode { return "S\(s) E\(e)" }
        if let s = pick.season { return "Season \(s)" }
        return pick.item.title
    }

    /// Real-Debrid refused it: tell the server so no search offers it again, and move to the next one.
    private func skipBlocked(_ t: Torrent) {
        SmartGet.reportBlocked(t)
        let after = rows.firstIndex(where: { $0.id == t.id }).flatMap { i in rows.indices.contains(i + 1) ? rows[i + 1].id : nil }
        withAnimation(Theme.standard) {
            blocked.insert(t.id)
            rebuild()
            page = after ?? rows.first?.id
            notice = "Blocked. Next one"
        }
        Haptic.fail()
        Task { try? await Task.sleep(for: .seconds(2)); withAnimation(Theme.standard) { notice = nil } }
    }

    private func load(force: Bool) async {
        loading = true; loadProblem = nil
        if force { smart = nil; torrents = []; blocked = [] }
        // the Smart Get the voice command already started: sources and the pick in one call
        if !force, let pre = WatchState.shared.takePending(for: pick) {
            loading = false; choosing = true
            if let r = await pre.value, !r.torrents.isEmpty {
                torrents = r.torrents; smart = r.pick; rebuild()
                withAnimation(Theme.enter) { choosing = false; page = rows.first?.id }
                Haptic.tap()
                if let hashes = try? await APIService.shared.fetchUserTorrentHashes() { owned = hashes }
                return
            }
            choosing = false; loading = true
        }
        let imdb = await APIService.shared.fetchImdbId(for: pick.item.underlyingMedia)
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(2 * attempt)) }
            do {
                let found = try await APIService.shared.searchTorrents(query: pick.query, imdbId: imdb, tmdbId: pick.item.isShow ? nil : pick.item.id, forceRefresh: force)
                if found.isEmpty {
                    withAnimation(Theme.enter) { torrents = found; loading = false }
                    loadProblem = Problem(icon: "magnifyingglass", title: "No sources", detail: "Nothing found for \(pick.query).")
                } else {
                    // let Dionysus choose before showing anything, so the first screen is the answer
                    torrents = found; choosing = true; loading = false
                    smart = await SmartPicker.pick(item: pick.item, season: pick.season, episode: pick.episode, wholeSeries: pick.wholeSeries,
                                                   said: WatchState.shared.heard, from: found.filter { $0.magnet != nil })
                    rebuild()
                    withAnimation(Theme.enter) { choosing = false; page = rows.first?.id }
                    Haptic.tap()
                }
                do { owned = try await APIService.shared.fetchUserTorrentHashes() } catch { loadProblem = Problem(error) }
                return
            } catch { loadProblem = Problem(error) }
        }
        withAnimation(Theme.standard) { loading = false }
        Haptic.fail()
    }
}

/// One source on its own screen: the badges large, the size, the seeds, then Get.
struct SourcePage: View {
    let pick: SourcePick
    let torrent: Torrent
    let owned: Bool
    var suggestion: Suggestion? = nil
    var onOthers: () -> Void = {}
    var onBlocked: () -> Void = {}
    @State private var fill = FillState.idle
    @Environment(\.isCurrentSource) private var current

    struct Suggestion: Equatable { let reason: String; let second: Bool }
    @State private var failure: Problem?
    @State private var details = false

    enum FillState: Equatable { case idle, filling(Double), full, drained }
    private var recommended: Bool { suggestion.map { !$0.second } ?? false }

    var body: some View {
        ZStack {
            // taller than the screen (a problem card, a long name): scroll to Get first, then page on
            GeometryReader { g in
            ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    if let suggestion {
                        GrapeMark(color: Theme.lamp).frame(width: 12, height: 12)
                        Text(suggestion.second ? "ALSO GOOD" : "RECOMMENDED").font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(Theme.lamp)
                    }
                    Spacer(minLength: 0)
                    if recommended {
                        Button { details = true } label: {
                            Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.ink2)
                                .frame(width: 34, height: 24).glassEffect(.regular, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Full name")
                    }
                }
                HStack(spacing: 5) {
                    ResolutionBadge(quality: torrent.quality)
                    FormatMarks(name: torrent.name)
                }
                HStack(spacing: 8) {
                    if let size = torrent.size { Text(size).font(.system(size: 15, weight: .semibold)).monospacedDigit() }
                    if torrent.rdCached == true { InstantBadge().scaleEffect(0.8) } else { SignalBars(seeds: Int(torrent.seeders ?? "") ?? 0) }
                }
                // recommended: why, and the full name behind the dots. Any other: its name, to check the title
                if recommended, let suggestion, !suggestion.reason.isEmpty {
                    Text(suggestion.reason).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(ReleaseName.readable(torrent.name)).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.ink2).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let failure { ProblemCard(problem: failure, compact: true) }
                bottom
            }
            .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 4)
            .frame(minHeight: g.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            }
            if fill != .idle { WineFillScreen(state: fill).allowsHitTesting(false).ignoresSafeArea().transition(.identity) }
        }
        .sheet(isPresented: $details) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("FULL NAME").font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(Theme.lamp)
                    Text(ReleaseName.readable(torrent.name)).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text([torrent.size, torrent.seeders.map { "\($0) seeds" }, torrent.provider].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.ink3)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
            }
        }
        #if DEBUG
        // DEBUG -fillDemo: the fill on fake steps, for the simulator (no Real-Debrid call).
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-fillDemo"), fill == .idle else { return }
            try? await Task.sleep(for: .seconds(1.5)); Haptic.start(); withAnimation(Theme.standard) { fill = .filling(0.06) }
            try? await Task.sleep(for: .seconds(0.9)); withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.5)) { fill = .filling(0.55) }
            try? await Task.sleep(for: .seconds(0.6)); withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.4)) { fill = .filling(0.92) }
            try? await Task.sleep(for: .seconds(0.45)); withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.25)) { fill = .full }
            try? await Task.sleep(for: .seconds(1.0)); withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 0.5)) { fill = .drained }
        }
        #endif
    }

    @ViewBuilder private var bottom: some View {
        if owned || fill == .drained {
            HStack(spacing: 6) { DoneDot(size: 20); Text("In Library").font(.system(size: 15, weight: .bold)) }
                .foregroundStyle(Color(red: 155 / 255, green: 224 / 255, blue: 127 / 255))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Theme.ivy.opacity(0.16), in: Capsule())
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
            HStack(spacing: 6) {
                Button { get() } label: {
                    Text("Get").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.glass)
                .tint(Color.white.opacity(0.14))
                .handGestureShortcut(.primaryAction, isEnabled: current && fill == .idle)
                if suggestion != nil {
                    Button(action: onOthers) {
                        Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold)).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.glass)
                    .tint(Color.white.opacity(0.14))
                    .accessibilityLabel("Other sources")
                }
            }
            .opacity(fill == .idle ? 1 : 0).scaleEffect(fill == .idle ? 1 : 0.92)
            .disabled(fill != .idle)
        }
    }

    /// The real steps drive the level: add the magnet (to about half), select the files (nearly full), done.
    private func get() {
        guard let magnet = torrent.magnet else { return }
        failure = nil
        Haptic.start()
        withAnimation(Theme.standard) { fill = .filling(0.06) }
        Task {
            do {
                let added = try await APIService.shared.addMagnetForInspection(magnet: magnet)
                withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.5)) { fill = .filling(0.55) }
                Haptic.tap()
                try await APIService.shared.confirmTorrentSelection(id: added.torrentId)
                withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.4)) { fill = .filling(0.92) }
                Haptic.tap()
                try? await Task.sleep(for: .milliseconds(220))
                withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.25)) { fill = .full }
                Haptic.success()
                try? await Task.sleep(for: .milliseconds(1000))
                withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 0.5)) { fill = .drained }
            } catch {
                if SmartGet.isBlocked(error) {
                    withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 0.45)) { fill = .idle }
                    onBlocked()
                    return
                }
                withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 0.45)) { fill = .idle; failure = Problem(error) }
                Haptic.fail()
            }
        }
    }
}

/// Wine rising over the whole screen with a soft two-layer wave. Full turns ivy; drained runs off the bottom.
struct WineFillScreen: View {
    let state: SourcePage.FillState
    private var level: Double {
        switch state { case .idle: 0; case .filling(let p): p; case .full: 1.04; case .drained: -0.1 }
    }
    private var ivy: Bool { state == .full || state == .drained }
    private var deep: Color { ivy ? Color(red: 34 / 255, green: 102 / 255, blue: 36 / 255) : Color(red: 122 / 255, green: 22 / 255, blue: 54 / 255) }
    private var bright: Color { ivy ? Color(red: 104 / 255, green: 196 / 255, blue: 84 / 255) : Theme.wine }
    var body: some View {
        TimelineView(.animation(paused: state == .idle)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let amp = state == .full ? 1.0 : 5.5
            ZStack {
                LiquidShape(level: level, phase: t * 1.9 + 1.3, amplitude: amp * 0.9).fill(deep.opacity(0.95))
                LiquidShape(level: level, phase: -t * 2.3, amplitude: amp).fill(LinearGradient(colors: [bright, deep], startPoint: .top, endPoint: .bottom))
                Image(systemName: "checkmark").font(.system(size: 30, weight: .heavy)).foregroundStyle(.white)
                    .frame(width: 64, height: 64).background(.white.opacity(0.16), in: Circle())
                    .scaleEffect(state == .full ? 1 : 1.5).opacity(state == .full ? 1 : 0)
                    .animation(.spring(response: 0.32, dampingFraction: 0.62), value: state == .full)
            }
        }
        .animation(.easeOut(duration: 0.28), value: ivy)
    }
}

/// The liquid's surface at a level (0 empty, 1 full), with a sine wave.
struct LiquidShape: Shape {
    var level: Double
    var phase: Double
    var amplitude: Double
    var animatableData: Double { get { level } set { level = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let top = r.maxY - r.height * level
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        for i in 0...40 {
            let x = r.minX + r.width * Double(i) / 40
            p.addLine(to: CGPoint(x: x, y: top + amplitude * sin(Double(i) / 40 * .pi * 1.7 + phase)))
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.closeSubpath()
        return p
    }
}

/// Loading as the grape, breathing.
struct LoadingGrape: View {
    @State private var on = false
    var body: some View {
        GrapeMark(color: Theme.lamp).frame(width: 34, height: 34)
            .opacity(on ? 1 : 0.35).scaleEffect(on ? 1 : 0.88)
            .padding(.vertical, 18)
            .onAppear { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { on = true } }
            .accessibilityLabel("Loading")
    }
}

extension EnvironmentValues {
    /// The source page on screen; only its Get answers a double tap.
    @Entry var isCurrentSource = false
}

/// The page that is coming, drawn in the dark while the sources load: badge, size, a line of text, Get.
struct SourceSkeleton: View {
    let choosing: Bool
    @State private var lit = false
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) {
                GrapeMark(color: Theme.lamp).frame(width: 12, height: 12)
                Text(choosing ? "CHOOSING" : "SEARCHING").font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(Theme.lamp)
            }
            HStack(spacing: 5) { bar(44, 22); bar(34, 22) }
            bar(78, 16)
            bar(.infinity, 11)
            bar(110, 11)
            Spacer(minLength: 0)
            bar(.infinity, 44, radius: 22)
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 4)
        .opacity(lit ? 1 : 0.55)
        .onAppear { withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { lit = true } }
        .accessibilityLabel(choosing ? "Choosing a source" : "Searching")
    }
    private func bar(_ w: CGFloat, _ h: CGFloat, radius: CGFloat = 6) -> some View {
        RoundedRectangle(cornerRadius: radius).fill(Color.white.opacity(0.13)).frame(maxWidth: w == .infinity ? .infinity : w).frame(width: w == .infinity ? nil : w, height: h)
    }
}

enum ReleaseName {
    /// "JoJos.Bizarre.Adventure.S06E03.1080p" reads as "JoJos Bizarre Adventure S06E03 1080p".
    static func readable(_ name: String) -> String {
        name.replacingOccurrences(of: "[._]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}
