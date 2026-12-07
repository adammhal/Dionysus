import SwiftUI

/// Sources, best first. One tap adds to Real-Debrid.
struct SourcesView: View {
    let pick: SourcePick
    @State private var torrents: [Torrent] = []
    @State private var owned: Set<String> = []
    @State private var loading = true
    @State private var failed = false
    @State private var phases: [String: AddPhase] = [:]
    @State private var instantOnly = false
    @State private var problems: [String: Problem] = [:]
    @State private var loadProblem: Problem?

    enum AddPhase { case working, done, failed }

    private var rows: [Torrent] {
        ReleaseMatcher.filter(torrents.filter { $0.magnet != nil }, season: pick.season, episode: pick.episode)
            .filter { !instantOnly || $0.rdCached == true }
            .sorted { key($0) > key($1) }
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
        List {
            Section {
                if loading { LoadingGrape().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                else if failed || rows.isEmpty { empty.listRowBackground(Color.clear) }
                else if let loadProblem { ProblemCard(problem: loadProblem, compact: true).listRowBackground(Color.clear) }
                ForEach(rows) { t in
                    row(t)
                    if phases[t.id] == .failed, let p = problems[t.id] {
                        ProblemCard(problem: p, compact: true)
                            .listRowBackground(Color.clear)
                            .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
                    }
                }
            } header: { header }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { withAnimation(Theme.standard) { instantOnly.toggle() }; Haptic.tap() } label: {
                    Image(systemName: instantOnly ? "bolt.fill" : "bolt")
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(instantOnly ? Theme.ivyInk : Theme.ink)
                }
                .tint(instantOnly ? Theme.ivy : Color.white.opacity(0.14))
                .accessibilityLabel("Instant only")
            }
        }
        .task { await load() }
    }

    private var title: String {
        if let s = pick.season, let e = pick.episode { return "S\(s) E\(e)" }
        if let s = pick.season { return "Season \(s)" }
        return pick.item.title
    }

    private var header: some View {
        HStack(spacing: 6) {
            Poster(path: pick.item.underlyingMedia.posterPath, size: "w92").frame(width: 22, height: 33)
            Text(pick.item.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            if pick.wholeSeries { Image(systemName: "square.stack.fill").font(.system(size: 11)).foregroundStyle(Theme.wine) }
        }
        .textCase(nil)
    }

    private var empty: some View {
        VStack(spacing: 8) {
        if let loadProblem { ProblemCard(problem: loadProblem, compact: true) }
        Button { Task { await load() } } label: {
            Image(systemName: "arrow.clockwise").font(.system(size: 20, weight: .semibold))
                .frame(width: 52, height: 52)
        }
        .buttonStyle(.glass)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Search again")
        }
    }

    private func row(_ t: Torrent) -> some View {
        let have = phases[t.id] == .done || t.infoHash.map { owned.contains($0.lowercased()) } == true
        return Button { add(t) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        ResolutionBadge(quality: t.quality)
                        FormatMarks(name: t.name)
                    }
                    HStack(spacing: 6) {
                        if let size = t.size { FormatBadge(text: size) }
                        SignalBars(seeds: Int(t.seeders ?? "") ?? 0)
                    }
                    Text(t.name).font(.system(size: 10)).foregroundStyle(Theme.ink3).lineLimit(1)
                }
                Spacer(minLength: 2)
                trailing(t, have: have)
            }
            .padding(.vertical, 3)
        }
        .disabled(have || phases[t.id] == .working)
    }

    @ViewBuilder private func trailing(_ t: Torrent, have: Bool) -> some View {
        ZStack {
            if have { DoneDot(size: 30) }
            else if phases[t.id] == .working { ProgressView().controlSize(.small) }
            else if phases[t.id] == .failed {
                Image(systemName: "exclamationmark").font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(.white).frame(width: 30, height: 30).background(Theme.danger, in: Circle())
            } else {
                Image(systemName: t.rdCached == true ? "bolt.fill" : "plus")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(t.rdCached == true ? Theme.ivyInk : Theme.ink)
                    .frame(width: 30, height: 30)
                    .background(t.rdCached == true ? AnyShapeStyle(Theme.ivy) : AnyShapeStyle(Theme.ink.opacity(0.14)), in: Circle())
            }
        }
        .frame(width: 30, height: 30)
        .transition(.scale.combined(with: .opacity))
        .animation(Theme.morph, value: phases[t.id])
        .animation(Theme.morph, value: have)
    }

    private func add(_ t: Torrent) {
        guard let magnet = t.magnet else { return }
        Haptic.tap()
        phases[t.id] = .working
        problems[t.id] = nil
        Task {
            do {
                try await APIService.shared.addAndSelectTorrent(magnet: magnet)
                phases[t.id] = .done
                Haptic.success()
            } catch {
                withAnimation(Theme.enter) { phases[t.id] = .failed; problems[t.id] = Problem(error) }
                Haptic.fail()
            }
        }
    }

    private func load() async {
        loading = true; failed = false; loadProblem = nil
        let imdb = await APIService.shared.fetchImdbId(for: pick.item.underlyingMedia)
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(2 * attempt)) }
            do {
                let found = try await APIService.shared.searchTorrents(query: pick.query, imdbId: imdb, tmdbId: pick.item.isShow ? nil : pick.item.id)
                withAnimation(Theme.enter) { torrents = found; loading = false }
                if found.isEmpty { loadProblem = Problem(icon: "magnifyingglass", title: "No sources", detail: "Nothing found for \(pick.query).") }
                else { Haptic.tap() }
                do { owned = try await APIService.shared.fetchUserTorrentHashes() }
                catch { loadProblem = Problem(error) }
                return
            } catch { loadProblem = Problem(error) }
        }
        withAnimation(Theme.standard) { loading = false; failed = true }
        Haptic.fail()
    }
}

/// Loading as the grape, breathing.
struct LoadingGrape: View {
    @State private var on = false
    var body: some View {
        GrapeMark().frame(width: 34, height: 34)
            .opacity(on ? 1 : 0.35).scaleEffect(on ? 1 : 0.88)
            .padding(.vertical, 18)
            .onAppear { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { on = true } }
            .accessibilityLabel("Loading")
    }
}
