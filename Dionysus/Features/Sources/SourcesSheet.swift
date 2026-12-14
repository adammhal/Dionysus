import SwiftUI

/// The Sources button. The panel grows out of it and shrinks back into it.
struct SourcesLauncher: View {
    @EnvironmentObject var state: AppState
    let item: MediaItem
    var season: Int? = nil
    var episode: Int? = nil
    var compact = false
    /// Theatre: on a title's page Sources is the one wine element.
    var wine = false
    @State private var frame: CGRect = .zero
    @State private var got = false
    @State private var taps = 0
    var body: some View {
        Button {
            taps += 1
            state.sources = .init(item: item, season: season, episode: episode, from: frame, onGot: { got = true }, fromWine: wine)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: got ? "checkmark" : "bolt.fill").contentTransition(.symbolEffect(.replace))
                Text("Sources")
            }
            .frame(maxWidth: compact ? nil : .infinity)
        }
        .buttonStyle(PrimaryCapsuleStyle(wine: wine))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .opacity(state.sources?.from == frame && frame != .zero ? 0 : 1)
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
    }
}

/// A window that grows out of the control you touched and shrinks back into it. Swipe the grabber down to close.
struct GrowPanel<Content: View>: View {
    @EnvironmentObject private var appState: AppState
    private var sideFrame: CGRect? { appState.side == nil ? nil : appState.sideFrame }
    let from: CGRect
    let fromColor: Color
    let fromRadius: CGFloat
    var fromLabel: AnyView? = nil
    /// nil: a tall window above the tab bar. Otherwise a centred card of this size.
    var size: CGSize? = nil
    let close: () -> Void
    @ViewBuilder let content: (_ close: @escaping () -> Void) -> Content
    @State private var open = false
    @State private var contentIn = false
    /// The pull-down, kept out of this view's body so dragging redraws only the offset, not the list.
    @State private var pull = PanelPull()

    var body: some View {
        GeometryReader { geo in
            let g = geo.frame(in: .global)
            let f = from.offsetBy(dx: -g.minX, dy: -g.minY)
            let to: CGRect = {
                if size == nil, let sf = sideFrame { let f = sf.offsetBy(dx: -g.minX, dy: -g.minY); return f.insetBy(dx: 10, dy: 10) }
                if let size { return CGRect(x: (geo.size.width - size.width) / 2, y: (geo.size.height - size.height) / 2, width: size.width, height: size.height) }
                if geo.size.width > 700 {
                    // iPad and Mac: a centred window rather than a near full-screen sheet
                    let w = min(680, geo.size.width - 80), h = geo.size.height * 0.82
                    return CGRect(x: (geo.size.width - w) / 2, y: (geo.size.height - h) / 2, width: w, height: h)
                }
                let top = geo.safeAreaInsets.top + 64, bottom = geo.safeAreaInsets.bottom + 18
                return CGRect(x: 14, y: top, width: geo.size.width - 28, height: geo.size.height - top - bottom)
            }()
            let r = open ? to : f
            ZStack(alignment: .topLeading) {
                PanelDimmer(pull: pull, open: open).onTapGesture(perform: dismiss)
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: open ? 26 : fromRadius).fill(open ? Theme.raised : fromColor)
                        .overlay(RoundedRectangle(cornerRadius: open ? 26 : fromRadius).strokeBorder(open ? Theme.hair : .clear))
                    if contentIn {
                        VStack(spacing: 0) {
                            Capsule().fill(Theme.ink3).frame(width: 38, height: 5).padding(.top, 8).padding(.bottom, 2)
                                .frame(maxWidth: .infinity).contentShape(Rectangle())
                                // global space: the grabber moves with the panel, so local translation would feed back on itself
                                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { pull.y = max(0, $0.translation.height) }.onEnded { v in
                                    if v.translation.height > 110 || v.predictedEndTranslation.height > 300 { dismiss() } else { withAnimation(Theme.standard) { pull.y = 0 } }
                                })
                            content(dismiss)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 26))
                        .transition(.opacity.combined(with: .offset(y: 12)))
                    } else if !open, let fromLabel { fromLabel }
                }
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
                .modifier(PullOffset(pull: pull))
            }
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.62)) { open = true }
            withAnimation(Theme.enter.delay(0.26)) { contentIn = true }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: open)
    }
    private func dismiss() {
        withAnimation(.easeOut(duration: 0.12)) { contentIn = false }
        withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.46).delay(0.06)) { open = false; pull.y = 0 } completion: { close() }
    }
}

@Observable final class PanelPull { var y: CGFloat = 0 }

/// Moves the panel with the finger. Only this modifier reads the drag, so the content is not rebuilt per frame.
private struct PullOffset: ViewModifier {
    let pull: PanelPull
    func body(content: Content) -> some View { content.offset(y: pull.y) }
}

/// The dark behind the panel; it lifts as the panel is pulled down.
private struct PanelDimmer: View {
    let pull: PanelPull
    let open: Bool
    var body: some View {
        Color.black.opacity(open ? 0.5 * (1 - min(pull.y, 300) / 300) : 0).ignoresSafeArea()
    }
}

/// Sources: from the white Sources capsule, or from an episode card.
struct SourcesPanel: View {
    @EnvironmentObject var state: AppState
    let request: AppState.SourcesRequest
    var body: some View {
        GrowPanel(from: request.from,
                  fromColor: request.fromCard ? Theme.tile : request.fromWine ? Theme.wine : Color(white: 0.96),
                  fromRadius: request.fromCard ? 15 : request.from.height / 2,
                  fromLabel: request.fromCard ? nil : AnyView(HStack(spacing: 7) { Image(systemName: "bolt.fill"); Text("Sources") }.font(.system(size: 17, weight: .semibold)).foregroundStyle(request.fromWine ? .white : .black).frame(maxHeight: .infinity)),
                  close: { state.sources = nil }) { close in
            SourcesSheet(item: request.item, season: request.season, episode: request.episode, onGot: request.onGot, onClose: close)
        }
    }
}

/// Sources for a movie, an episode, or a whole season (episode nil, season set).
struct SourcesSheet: View {
    @EnvironmentObject var state: AppState
    let item: MediaItem
    let season: Int?
    let episode: Int?
    var onGot: () -> Void = {}
    var onClose: () -> Void = {}
    @StateObject private var vm = LibraryViewModel()
    @State private var filter = "All"
    @State private var nameQuery = ""
    @State private var customQuery: String?
    @State private var searching = false
    @State private var openID: String?
    @State private var phases: [String: GetButton.Phase] = [:]
    @State private var problems: [String: Problem] = [:]
    @State private var inspecting: Torrent?
    @State private var confirmedInspect = false
    @State private var imdb: String?
    @State private var smart: SmartPick?
    @State private var blocked: Set<String> = []
    @State private var notice: String?
    @FocusState private var nameFocus: Bool

    private var query: String {
        if let season, let episode { return "\(item.title) S\(String(format: "%02d", season))E\(String(format: "%02d", episode))" }
        if let season { return "\(item.title) S\(String(format: "%02d", season))" }
        if item.isShow { return item.title }
        return "\(item.title) \(item.year)"
    }
    /// The season and episode the list is for: typed into the search ("s06e02") or from the card that opened it.
    private var target: (season: Int?, episode: Int?) {
        if let custom = customQuery, let t = ReleaseMatcher.target(in: custom) { return (t.season, t.episode) }
        if customQuery != nil { return (nil, nil) }
        return (season, episode)
    }
    private var rows: [Torrent] {
        let sorted = ReleaseMatcher.filter(vm.torrents.filter { $0.magnet != nil && !blocked.contains($0.id) }, season: target.season, episode: target.episode)
            .filter { filter == "All" || (filter == "4K" && $0.quality == "2160p") || (filter == "1080" && $0.quality == "1080p") || (filter == "instant" && $0.rdCached == true) }
            .filter { nameQuery.isEmpty || nameQuery == (customQuery ?? query) || $0.name.localizedCaseInsensitiveContains(nameQuery) }
            .sorted { ($0.rdCached == true ? 1 : 0, rank($0.quality)) > ($1.rdCached == true ? 1 : 0, rank($1.quality)) }
        // Smart Get's pick on top, then its backup when it isn't sure
        let lead = leadIDs.filter { id in sorted.contains { $0.id == id } }
        return lead.compactMap { id in sorted.first { $0.id == id } } + sorted.filter { !lead.contains($0.id) }
    }
    private var leadIDs: [String] { [smart?.pickId, smart?.sure == true ? nil : smart?.backupId].compactMap { $0 } }
    /// The first of the pick and its backup still in the list.
    private var recommendedID: String? { leadIDs.first { id in rows.contains { $0.id == id } } }
    private func rank(_ q: String?) -> Int { ["2160p": 4, "1080p": 3, "720p": 2, "480p": 1][q ?? ""] ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            header
            filters
            LoadBar(active: vm.isLoading).padding(.horizontal, 16).padding(.bottom, 6)
            if let notice {
                HStack(spacing: 8) {
                    Image(systemName: "nosign").foregroundStyle(Theme.danger)
                    Text(notice).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink2)
                }
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16).padding(.bottom, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let p = vm.rdProblem {
                HStack(spacing: 8) {
                    Image(systemName: "key.slash.fill").foregroundStyle(Theme.danger)
                    Text(p).font(.system(size: 13)).foregroundStyle(Theme.ink2).lineLimit(2)
                }
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .background(Theme.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
            if vm.isLoading && vm.torrents.isEmpty { Spacer() }
            else if let err = vm.errorMessage, vm.torrents.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 26)).foregroundStyle(Theme.danger)
                    Text(err).font(.system(size: 14)).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
                    Button { Task { await load(force: true) } } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(PrimaryCapsuleStyle())
                }
                .padding(40).frame(maxHeight: .infinity)
            } else { list }
        }
        .background { ZStack(alignment: .top) { Theme.raised; StagePool(strength: 0.55).frame(width: 320, height: 170).offset(y: -84) }.clipped() }  // a faint lamp over the panel
        .task { await load(force: false) }
        .sheet(item: $inspecting, onDismiss: { if !confirmedInspect { Task { await vm.cancelPendingTorrent() } }; confirmedInspect = false }) { t in inspection(t) }
    }

    private func load(force: Bool) async {
        imdb = await APIService.shared.fetchImdbId(for: item.underlyingMedia)
        if force { smart = nil; blocked = [] }
        await vm.fetchTorrents(for: customQuery ?? query, imdbId: imdb, tmdbId: item.isShow ? nil : item.id, forceRefresh: force)
        // Smart Get: the source Adam would choose, opened and ready
        let found = vm.torrents.filter { $0.magnet != nil }
        guard !found.isEmpty, let p = await SmartPicker.pick(item: item, season: target.season, episode: target.episode, wholeSeries: false, from: found) else { return }
        withAnimation(Theme.enter) {
            smart = p
            if openID == nil { openID = recommendedID }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if !searching { Text("Sources").font(.system(size: 22, weight: .bold)).transition(.opacity) }
            if let season { FormatBadge(text: episode.map { "S\(season) E\($0)" } ?? "S\(season)", solid: true) }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink2)
                if searching {
                    TextField("Search", text: $nameQuery).focused($nameFocus).font(.system(size: 15)).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { customQuery = nameQuery; nameQuery = ""; Task { await load(force: false) } }
                }
            }
            .padding(.horizontal, 10).frame(height: 34).frame(maxWidth: searching ? .infinity : 34)
            .background(Color.white.opacity(0.09), in: Capsule())
            .onTapGesture { if !searching { nameQuery = customQuery ?? query }; withAnimation(Theme.morph) { searching = true }; nameFocus = true }
            if !searching { Spacer(minLength: 0) }
            if !searching {
                Button { Task { await load(force: true) } } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.ink2)
                        .frame(width: 34, height: 34).background(Color.white.opacity(0.09), in: Circle())
                        .rotationEffect(.degrees(vm.isLoading ? 360 : 0))
                        .animation(vm.isLoading ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: vm.isLoading)
                }
                .buttonStyle(.plain).disabled(vm.isLoading)
                .sensoryFeedback(.impact(weight: .light), trigger: vm.isLoading)
            }
            Text("\(rows.count)").font(.system(size: 15, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                .padding(.horizontal, 11).frame(minWidth: 40, minHeight: 30).background(Color.white.opacity(0.08), in: Capsule())
                .animation(Theme.standard, value: rows.count)
            Button { if searching && nameQuery.isEmpty { withAnimation(Theme.morph) { searching = false } } else if searching { nameQuery = "" } else { onClose() } } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.ink2).frame(width: 34, height: 34).background(Color.white.opacity(0.09), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 12)
        .animation(Theme.morph, value: searching)
    }

    private var filters: some View {
        Picker("Filter", selection: $filter) {
            Text("All").tag("All"); Text("4K").tag("4K"); Text("1080").tag("1080")
            Text("Instant").tag("instant")
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16).padding(.bottom, 8)
        .sensoryFeedback(.selection, trigger: filter)
    }

    private var skeleton: some View {
        VStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.05)).frame(width: 44, height: 26)
                    RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.05)).frame(width: CGFloat([150, 110, 170, 90, 130, 100, 150][i]), height: 20)
                    Spacer()
                }
                .frame(height: 64).padding(.horizontal, 16)
            }
            Spacer()
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(rows) { t in row(t) }
            }
            .padding(.horizontal, 8).padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .refreshable { await load(force: true) }
        .animation(Theme.standard, value: filter)
        .animation(Theme.standard, value: nameQuery)
    }

    @ViewBuilder private func row(_ t: Torrent) -> some View {
        let open = openID == t.id
        let owned = t.infoHash.map { vm.existingTorrentHashes.contains($0) } ?? false
        let recommended = recommendedID == t.id
        VStack(alignment: .leading, spacing: 0) {
            if recommended, let smart {
                HStack(spacing: 6) {
                    GrapeMark(color: Theme.lamp).frame(width: 12, height: 12)
                    Text("RECOMMENDED").font(.system(size: 11, weight: .bold)).tracking(1.3).foregroundStyle(Theme.lamp)
                    Text(t.id == smart.pickId ? smart.reason : "The next best match").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink2).lineLimit(1)
                }
                .padding(.top, 12)
                .transition(.opacity)
            }
            HStack(spacing: 10) {
                ResolutionBadge(quality: t.quality)
                FormatMarks(name: t.name)
                Spacer(minLength: 4)
                Text(t.formattedSize).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                Group {
                    if owned { DoneDot() } else if t.rdCached == true { InstantBadge() } else { SignalBars(seeds: Int(t.seeders ?? "") ?? 0) }
                }
                .frame(width: 28)
            }
            .frame(height: 64)
            if open {
                HStack(spacing: 12) {
                    Text(ReleaseName.readable(t.name)).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(3)
                    Spacer(minLength: 0)
                    Button { inspect(t) } label: {
                        Image(systemName: "eye.fill").font(.system(size: 13, weight: .semibold)).frame(width: 34, height: 34).background(Color.white.opacity(0.1), in: Circle())
                    }
                    .buttonStyle(.plain)
                    if !owned { GetButton(phase: phases[t.id] ?? .idle) { get(t) } }
                }
                .padding(.bottom, 12)
                .transition(.opacity.combined(with: .move(edge: .top)))
                if phases[t.id] == .failed, let p = problems[t.id] {
                    ProblemCard(problem: p).padding(.bottom, 12)
                        .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, 8)
        .background { SourceRowLight(phase: phases[t.id] ?? .idle).clipShape(RoundedRectangle(cornerRadius: 12)) }
        .background(open ? Color.white.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 12))
        .overlay { if recommended { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.lamp.opacity(0.28)) } }
        .opacity(openID == nil || open ? 1 : 0.4)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(Theme.enter) { openID = open ? nil : t.id } }
        .sensoryFeedback(.impact(weight: .light), trigger: open)
    }

    private func get(_ t: Torrent) {
        guard let magnet = t.magnet, phases[t.id] == nil || phases[t.id] == .failed else { return }
        withAnimation(Theme.standard) { problems[t.id] = nil }
        phases[t.id] = .working(0.08)
        Task {
            let ramp = Task { @MainActor in
                var p = 0.08
                while !Task.isCancelled, p < 0.6 { try? await Task.sleep(for: .milliseconds(180)); p += 0.03; if case .working = phases[t.id] { phases[t.id] = .working(p) } }
            }
            await vm.startAddTorrent(magnet: magnet)
            guard vm.addState != .error, vm.pendingTorrentId != nil else { ramp.cancel(); fail(t); return }
            phases[t.id] = .working(0.7)
            let tid = vm.pendingTorrentId
            await vm.confirmTorrent()
            ramp.cancel()
            guard vm.addState == .success else { fail(t); return }
            phases[t.id] = .working(1)
            try? await Task.sleep(for: .milliseconds(260))
            phases[t.id] = .done
            LocalLibrary.shared.add(item, quality: t.quality)
            if let tid { LiveDownloads.shared.track(torrentId: tid, item: item, season: target.season, episode: target.episode, torrent: t) }
            onGot()
            try? await Task.sleep(for: .milliseconds(650))
            onClose()
            try? await Task.sleep(for: .milliseconds(560))
            state.landInLibrary(item)
        }
    }

    private func fail(_ t: Torrent) {
        if vm.addBlocked {
            SmartPicker.reportBlocked(t)
            let next = rows.firstIndex(where: { $0.id == t.id }).flatMap { i in rows.indices.contains(i + 1) ? rows[i + 1].id : nil }
            withAnimation(Theme.enter) {
                phases[t.id] = nil
                blocked.insert(t.id)
                openID = next
                notice = "Real-Debrid blocks that one. Next best is open."
            }
            Task { try? await Task.sleep(for: .seconds(3)); withAnimation(Theme.standard) { notice = nil } }
            return
        }
        withAnimation(Theme.enter) {
            phases[t.id] = .failed
            problems[t.id] = vm.addProblem ?? Problem(icon: "exclamationmark.triangle.fill", title: "Couldn't add", detail: "Real-Debrid didn't accept this source. Try another.")
        }
    }

    private func inspect(_ t: Torrent) {
        guard let magnet = t.magnet else { return }
        Task { await vm.startAddTorrent(magnet: magnet); if vm.pendingTorrentInfo != nil { inspecting = t } }
    }

    @ViewBuilder private func inspection(_ t: Torrent) -> some View {
        if let info = vm.pendingTorrentInfo {
            InspectSheet(info: info, quality: t.quality, vm: vm,
                         onGet: { confirmedInspect = true; inspecting = nil; let tid = vm.pendingTorrentId; Task { await vm.confirmTorrent(); LocalLibrary.shared.add(item, quality: t.quality); if vm.addState == .success, let tid { LiveDownloads.shared.track(torrentId: tid, item: item, season: target.season, episode: target.episode, torrent: t) }; onGot(); phases[t.id] = .done } },
                         onCancel: { inspecting = nil })
        }
    }
}

/// A thin bar while the search runs. The backend sends no progress, so it eases toward the end and completes when results land.
struct LoadBar: View {
    let active: Bool
    @State private var p: CGFloat = 0
    @State private var shown = false
    var body: some View {
        GeometryReader { g in
            Capsule().fill(Color.white.opacity(0.08))
                .overlay(alignment: .leading) { Capsule().fill(Theme.wine).frame(width: g.size.width * p) }
        }
        .frame(height: 3)
        .opacity(shown ? 1 : 0)
        .onAppear { if active { start() } }
        .onChange(of: active) { _, a in if a { start() } else { finish() } }
    }
    private func start() {
        shown = true; p = 0
        withAnimation(.timingCurve(0.1, 0.6, 0.3, 1, duration: 8)) { p = 0.85 }
    }
    private func finish() {
        withAnimation(.easeOut(duration: 0.25)) { p = 1 } completion: { withAnimation(.easeOut(duration: 0.3)) { shown = false } }
    }
}
