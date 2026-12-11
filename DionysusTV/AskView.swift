import SwiftUI

/// Ask Dionysus, the watch's assistant on the TV. Say it with the Siri Remote mic or type it:
/// "add steel ball run episode 3". The art comes up at once, then the one source to get, already in focus.
@MainActor
final class AskModel: ObservableObject {
    enum Stage: Equatable { case idle, finding, choosing, found, missed, needsSeason }

    @Published var stage: Stage = .idle
    @Published var heard = ""
    @Published var item: MediaItem?
    @Published var request: SourcesRequest?
    @Published var sources: SourcesModel?
    /// Titles that share the name, when the words did not settle it.
    @Published var choices: [MediaItem] = []
    private var cmd: VoiceCommand?

    func ask(_ text: String) async {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cmd = VoiceCommand(parsing: said, forceAdd: true)
        guard !cmd.title.isEmpty else { return }
        heard = said
        self.cmd = cmd
        withAnimation(TV.spring) { stage = .finding; item = nil; sources = nil; request = nil; choices = [] }
        // the full answer starts now; the title lands first so the art can come up
        let full = Task { await SmartGet.get(said: said, cmd) }
        guard let r = await SmartGet.resolve(said: said, cmd) else {
            full.cancel()
            withAnimation(TV.spring) { stage = .missed }
            return
        }
        if !r.alternatives.isEmpty {
            full.cancel()
            withAnimation(TV.spring) { choices = [r.item] + r.alternatives; stage = .choosing }
            return
        }
        withAnimation(.easeInOut(duration: 0.5)) { item = r.item }
        if r.needsSeason { full.cancel(); withAnimation(TV.spring) { stage = .needsSeason }; return }
        let req = SourcesRequest(item: r.item, season: r.season, episode: r.episode)
        request = req
        let model = SourcesModel(request: req)
        if let answer = await full.value, !answer.torrents.isEmpty {
            model.rows = answer.torrents
            model.pick = answer.pick
            model.loading = false
            if let lead = model.recommendedID, let i = model.rows.firstIndex(where: { $0.id == lead }) { model.rows.insert(model.rows.remove(at: i), at: 0) }
        } else {
            await model.load()
        }
        withAnimation(TV.spring) { sources = model; stage = .found }
    }
}

extension AskModel {
    /// One of the same-name titles was picked: on to its sources (or its seasons, for a show with none named).
    func choose(_ picked: MediaItem) async {
        withAnimation(.easeInOut(duration: 0.5)) { item = picked; choices = []; stage = .finding }
        if picked.isShow && cmd?.season == nil && cmd?.wholeSeries != true {
            withAnimation(TV.spring) { stage = .needsSeason }
            return
        }
        let req = SourcesRequest(item: picked, season: picked.isShow ? cmd?.season : nil, episode: picked.isShow ? cmd?.episode : nil)
        request = req
        let model = SourcesModel(request: req)
        await model.load()
        withAnimation(TV.spring) { sources = model; stage = .found }
    }
}

struct AskView: View {
    @StateObject private var model = AskModel()
    @EnvironmentObject private var router: TVRouter
    @State private var text = ""
    @State private var asked = ""
    @FocusState private var focus: Field?
    enum Field: Hashable { case field, get }

    var body: some View {
        NavigationStack {
        ZStack {
            HouseBackdrop(item: model.item, dim: model.item == nil ? 0 : 0.25)
            if model.item == nil {
                LampDrift(searching: model.stage == .finding).transition(.opacity)
            }
            VStack(alignment: .leading, spacing: 30) {
                Spacer(minLength: 0)
                content
            }
            .padding(.horizontal, TV.margin).padding(.bottom, 90)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        }
        // the system search field: focusing it offers "hold the mic to dictate"
        .searchable(text: $router.askText, placement: .automatic, prompt: "Ask Dionysus")
        // that keyboard has no submit key, so a pause is the submit: dictation lands all at once
        .task(id: router.askText) {
            let t = router.askText.trimmingCharacters(in: .whitespaces)
            guard t.count >= 3, t != asked else { return }
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            asked = t
            await model.ask(t)
        }
        .onSubmit(of: .search) {
            let t = router.askText.trimmingCharacters(in: .whitespaces)
            guard t.count >= 3, t != asked else { return }
            asked = t
            Task { await model.ask(t) }
        }
        .onChange(of: model.stage) { _, s in if s == .found { focus = .get } }
    }

    @ViewBuilder private var content: some View {
        switch model.stage {
        case .idle:
            VStack(alignment: .leading, spacing: 18) {
                GrapeMark(color: Theme.lamp).frame(width: 64, height: 64)
                Text("What should I add?").font(.system(size: 64, weight: .bold)).foregroundStyle(Theme.ink)
                Text("Try \u{201C}Add Steel Ball Run episode 3.\u{201D}")
                    .font(.system(size: 28)).foregroundStyle(Theme.ink2)
            }
            .transition(.opacity)
        case .finding:
            VStack(alignment: .leading, spacing: 20) {
                if let item = model.item { TitleMark(item: item, maxWidth: 680, maxHeight: 200) }
                Text("\u{201C}\(model.heard)\u{201D}").font(.system(size: 34, weight: .semibold)).foregroundStyle(Theme.ink)
            }
            .transition(.opacity)
        case .choosing:
            VStack(alignment: .leading, spacing: 26) {
                Text("Which one?").font(.system(size: 52, weight: .bold)).foregroundStyle(Theme.ink)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 44) {
                        ForEach(model.choices) { c in
                            VStack(alignment: .leading, spacing: 14) {
                                Button { Task { await model.choose(c) } } label: { PosterCard(item: c, width: 220) }
                                    .buttonStyle(LitCardStyle())
                                Text(c.title).font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                Text([c.isShow ? "Show" : "Movie", c.year].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                                    .font(.system(size: 22, weight: .medium)).foregroundStyle(Theme.lamp)
                            }
                            .frame(width: 220, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 30)
                }
                .scrollClipDisabled()
                .focusSection()
            }
            .transition(.opacity)
        case .found:
            if let item = model.item, let sources = model.sources, let req = model.request {
                FoundCard(item: item, request: req, sources: sources, focus: $focus)
                    .transition(.opacity.combined(with: .offset(y: 20)))
            }
        case .missed:
            VStack(alignment: .leading, spacing: 14) {
                Text("I couldn\u{2019}t find that.").font(.system(size: 52, weight: .bold)).foregroundStyle(Theme.ink)
                Text("\u{201C}\(model.heard)\u{201D}. Try the title another way.").font(.system(size: 28)).foregroundStyle(Theme.ink2)
            }
            .transition(.opacity)
        case .needsSeason:
            if let item = model.item {
                VStack(alignment: .leading, spacing: 24) {
                    TitleMark(item: item, maxWidth: 680, maxHeight: 200)
                    Text("Which season?").font(.system(size: 34, weight: .semibold)).foregroundStyle(Theme.lamp)
                    Button { router.tab = .home; router.openDetail = item } label: { Text("Choose a season") }
                        .buttonStyle(ActionStyle(primary: true))
                }
                .transition(.opacity)
            }
        }
    }

}

/// The answer: the title, what was asked for, the one source in focus (select it to get it), and the way to the rest.
private struct FoundCard: View {
    let item: MediaItem
    let request: SourcesRequest
    @ObservedObject var sources: SourcesModel
    var focus: FocusState<AskView.Field?>.Binding
    @EnvironmentObject private var router: TVRouter

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            TitleMark(item: item, maxWidth: 680, maxHeight: 200)
            Text(sources.target).font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.lamp)
            if let pick = sources.pick, sources.recommendedID != nil {
                Text(pick.reason).font(.system(size: 26)).foregroundStyle(Theme.ink2)
            }
            if let lead = sources.rows.first {
                SourceRow(torrent: lead, recommended: lead.id == sources.recommendedID, phase: sources.phases[lead.id] ?? .idle) {
                    Task { _ = await sources.get(lead) }
                }
                .frame(maxWidth: 1100)
                .focused(focus, equals: .get)
                if sources.phases[lead.id] == .done {
                    Label("In your library", systemImage: "checkmark.circle.fill").font(.system(size: 28, weight: .semibold)).foregroundStyle(Theme.ivy)
                }
            } else if let p = sources.problem {
                ProblemCard(problem: p).scaleEffect(1.5, anchor: .leading)
            }
            Button { router.openSources = request } label: { Text("Other sources") }
                .buttonStyle(ActionStyle())
        }
    }
}
