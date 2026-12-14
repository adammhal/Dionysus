import SwiftUI

extension SourcesRequest: Identifiable {
    var id: String { "\(item.key)-\(season ?? 0)-\(episode ?? 0)-\(query ?? "")" }
}

@MainActor
final class SourcesModel: ObservableObject {
    enum Phase: Equatable { case idle, working(Double), done, failed }

    @Published var rows: [Torrent] = []
    @Published var pick: SmartPick?
    @Published var phases: [String: Phase] = [:]
    @Published var problem: Problem?
    @Published var notice: String?
    @Published var loading = true

    let request: SourcesRequest
    init(request: SourcesRequest) { self.request = request }

    /// What the search asks for: the title and, for a show, the season or the episode.
    private var query: String {
        let t = request.item.title
        if let s = request.season, let e = request.episode { return "\(t) S\(String(format: "%02d", s))E\(String(format: "%02d", e))" }
        if let s = request.season { return "\(t) S\(String(format: "%02d", s))" }
        return request.item.isShow ? t : "\(t) \(request.item.year)"
    }

    var target: String {
        guard let s = request.season else { return request.item.isShow ? "Whole series" : request.item.year }
        if let e = request.episode { return "Season \(s)  ·  Episode \(e)" }
        return "Season \(s)"
    }

    var recommendedID: String? {
        [pick?.pickId, pick?.sure == true ? nil : pick?.backupId].compactMap { $0 }.first { id in rows.contains { $0.id == id } }
    }

    func load(force: Bool = false) async {
        loading = true; problem = nil
        if force { pick = nil }
        let imdb = await APIService.shared.fetchImdbId(for: request.item.underlyingMedia)
        do {
            let found = try await APIService.shared.searchTorrents(query: query, imdbId: imdb, tmdbId: request.item.isShow ? nil : request.item.id, forceRefresh: force)
            // matched and ranked off the main thread (on it, a big list stalled the page that asked)
            let s = request.season, e = request.episode
            rows = await Task.detached(priority: .userInitiated) {
                ReleaseMatcher.filter(found.filter { $0.magnet != nil }, season: s, episode: e).sorted { Self.key($0) > Self.key($1) }
            }.value
            loading = false
            if rows.isEmpty { problem = Problem(icon: "magnifyingglass", title: "No sources", detail: "Nothing found for \(query).") }
        } catch {
            loading = false
            problem = Problem(error)
            return
        }
        guard !rows.isEmpty, let p = await SmartPicker.pick(item: request.item, season: request.season, episode: request.episode,
                                                             wholeSeries: request.isShowWhole, from: rows) else { return }
        withAnimation(TV.spring) {
            pick = p
            if let lead = recommendedID, let i = rows.firstIndex(where: { $0.id == lead }) { rows.insert(rows.remove(at: i), at: 0) }
        }
    }

    nonisolated private static func key(_ t: Torrent) -> (Int, Int, Int) {
        (t.rdCached == true ? 1 : 0, ["2160p": 4, "1080p": 3, "720p": 2, "480p": 1][t.quality ?? ""] ?? 0, Int(t.seeders ?? "") ?? 0)
    }

    /// Adds the magnet, then confirms the files. A blocked release is reported and the next one takes its place.
    func get(_ t: Torrent) async -> Bool {
        guard let magnet = t.magnet else { return false }
        withAnimation(TV.spring) { phases[t.id] = .working(0.12); notice = nil }
        do {
            let (id, _) = try await APIService.shared.addMagnetForInspection(magnet: magnet)
            withAnimation(.easeOut(duration: 0.5)) { phases[t.id] = .working(0.6) }
            try await APIService.shared.confirmTorrentSelection(id: id)
            withAnimation(.easeOut(duration: 0.35)) { phases[t.id] = .working(1) }
            try? await Task.sleep(for: .milliseconds(260))
            withAnimation(TV.spring) { phases[t.id] = .done }
            LocalLibrary.shared.add(request.item, quality: t.quality)
            return true
        } catch {
            if SmartPicker.isBlocked(error) {
                SmartPicker.reportBlocked(t)
                withAnimation(TV.spring) {
                    phases[t.id] = nil
                    rows.removeAll { $0.id == t.id }
                    notice = "Real-Debrid blocks that one. The next best is first now."
                }
            } else {
                withAnimation(TV.spring) { phases[t.id] = .failed; problem = Problem(error) }
            }
            return false
        }
    }
}

extension SourcesRequest {
    var isShowWhole: Bool { item.isShow && season == nil }
}

/// Sources over the title's own art: who it is and what was asked for on the left, the releases on the right,
/// the recommended one first and already in focus.
struct SourcesView: View {
    let request: SourcesRequest
    @StateObject private var model: SourcesModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: String?

    init(request: SourcesRequest) {
        self.request = request
        _model = StateObject(wrappedValue: SourcesModel(request: request))
    }

    var body: some View {
        ZStack {
            HouseBackdrop(item: request.item, dim: 0.55)
            HStack(alignment: .top, spacing: 70) {
                VStack(alignment: .leading, spacing: 22) {
                    TitleMark(item: request.item, maxWidth: 560, maxHeight: 170)
                    Text(model.target).font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.lamp)
                    if let pick = model.pick, model.recommendedID != nil {
                        Text(pick.reason).font(.system(size: 26)).foregroundStyle(Theme.ink2).lineLimit(3)
                            .transition(.opacity)
                    }
                    if let notice = model.notice {
                        Label(notice, systemImage: "nosign").font(.system(size: 24, weight: .medium)).foregroundStyle(Theme.ink2)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                    Spacer()
                    Button { Task { await model.load(force: true) } } label: { Label("Search again", systemImage: "arrow.clockwise") }
                        .buttonStyle(ActionStyle())
                        .disabled(model.loading)
                }
                .frame(width: 600, alignment: .leading)
                .padding(.top, 120).padding(.bottom, 80)

                list.frame(maxWidth: .infinity)
            }
            .padding(.leading, TV.margin)
        }
        .task { await model.load() }
        .onChange(of: model.recommendedID) { _, id in if let id { focus = id } }
    }

    @ViewBuilder private var list: some View {
        if model.loading {
            VStack(spacing: 18) {
                ForEach(0..<6, id: \.self) { _ in RoundedRectangle(cornerRadius: 22).fill(Color.white.opacity(0.06)).frame(height: 128) }
            }
            .padding(.top, 120).padding(.trailing, TV.margin)
            .phaseAnimator([0.5, 1]) { v, p in v.opacity(p) } animation: { _ in .easeInOut(duration: 0.9) }
        } else if model.rows.isEmpty {
            VStack(alignment: .leading) {
                if let p = model.problem { ProblemCard(problem: p).scaleEffect(1.5, anchor: .topLeading) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 140)
        } else {
            ScrollView(.vertical) {
                LazyVStack(spacing: 18) {
                    ForEach(model.rows) { t in
                        SourceRow(torrent: t, recommended: t.id == model.recommendedID, phase: model.phases[t.id] ?? .idle) {
                            Task { if await model.get(t) { try? await Task.sleep(for: .seconds(1.1)); dismiss() } }
                        }
                        .focused($focus, equals: t.id)
                    }
                }
                .padding(.top, 110).padding(.bottom, 90).padding(.trailing, TV.margin).padding(.leading, 20)
            }
            .scrollClipDisabled()
        }
    }
}

/// One release: the facts as chips, its readable name, instant or seeds. Get fills the row with wine,
/// and it turns ivy when Real-Debrid has it.
struct SourceRow: View {
    let torrent: Torrent
    let recommended: Bool
    let phase: SourcesModel.Phase
    let action: () -> Void

    private var progress: Double { if case .working(let p) = phase { p } else if phase == .done { 1 } else { 0 } }
    private var marks: [String] {
        // whole words only: "ADVENTURE" is not Dolby Vision
        let n = " " + torrent.name.uppercased().replacingOccurrences(of: "[._\\-\\[\\]()]", with: " ", options: .regularExpression) + " "
        func has(_ w: String) -> Bool { n.range(of: "\\b\(w)\\b", options: .regularExpression) != nil }
        var m: [String] = []
        if has("DV") || has("DOVI") || has("DOLBY VISION") { m.append("DV") } else if has("HDR10\\+?") || has("HDR") { m.append("HDR") }
        if has("ATMOS") { m.append("ATMOS") }
        if has("REMUX") { m.append("REMUX") }
        return m
    }
    private var quality: String {
        switch torrent.quality { case "2160p": "4K"; case "1080p": "1080"; case "720p": "720"; case let q?: q.uppercased(); default: "SD" }
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                if recommended {
                    HStack(spacing: 10) {
                        GrapeMark(color: Theme.lamp).frame(width: 22, height: 22)
                        Text("RECOMMENDED").font(.system(size: 19, weight: .heavy)).tracking(2).foregroundStyle(Theme.lamp)
                    }
                }
                HStack(spacing: 12) {
                    TVChip(text: quality, solid: torrent.quality == "2160p")
                    ForEach(marks, id: \.self) { TVChip(text: $0) }
                    Spacer(minLength: 20)
                    if let size = torrent.size { Text(size).font(.system(size: 26, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.ink) }
                    if phase == .done {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).foregroundStyle(Theme.ivy).transition(.scale.combined(with: .opacity))
                    } else if torrent.rdCached == true {
                        Label("Instant", systemImage: "bolt.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.ivy)
                    } else if let s = torrent.seeders {
                        Label(s, systemImage: "person.2.fill").font(.system(size: 22, weight: .medium)).foregroundStyle(Theme.ink3)
                    }
                }
                Text(ReleaseName.readable(torrent.name)).font(.system(size: 23)).foregroundStyle(Theme.ink2).lineLimit(1)
            }
            .padding(.horizontal, 30).padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Theme.page.opacity(0.62)
                        Color.white.opacity(0.05)
                        (phase == .done ? Theme.ivy : Theme.wine).opacity(0.55).frame(width: g.size.width * progress)
                    }
                }
            }
        }
        .buttonStyle(LitCardStyle(radius: 22, lift: 1.025))
        .disabled(phase != .idle && phase != .failed)
    }
}
