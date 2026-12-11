import SwiftUI
import WatchKit

/// What a sources list is for: a movie, a whole show, a season, or one episode.
struct SourcePick: Hashable {
    let item: MediaItem
    var season: Int?
    var episode: Int?
    var wholeSeries = false

    var query: String {
        if let season, let episode { return "\(item.title) S\(String(format: "%02d", season))E\(String(format: "%02d", episode))" }
        if let season { return "\(item.title) S\(String(format: "%02d", season))" }
        if item.isShow { return item.title }
        return "\(item.title) \(item.year)"
    }
}

enum WatchRoute: Hashable {
    case results(String)
    case show(MediaItem)
    case sources(SourcePick)
    case library
    case episodes(MediaItem, season: Int, count: Int?)
    case choose([MediaItem])
}

/// One assistant session: a spoken command in, a stack of screens out.
@MainActor @Observable
final class WatchState {
    static let shared = WatchState()

    var path: [WatchRoute] = []
    var thinking = false
    var heard: String?
    var results: [String: [MediaItem]] = [:]
    var missed = false

    /// The full Smart Get for the screen that is opening; SourcesView awaits it instead of searching again.
    private(set) var pending: (pick: SourcePick, task: Task<SmartGetResult?, Never>)?
    /// The title the orb is opening into, for the moment between found and the next screen.
    var opening: MediaItem?
    private var lastCommand: VoiceCommand?

    /// Runs a spoken or typed command. Siri calls this too.
    /// The server understands the words (arcs too: "Steel Ball Run" is JoJo season 6); the poster shows in
    /// about 0.2 s while the sources and the pick finish behind it.
    func run(_ text: String, forceAdd: Bool = false) {
        let cmd = VoiceCommand(parsing: text, forceAdd: forceAdd)
        guard !cmd.title.isEmpty else { return }
        heard = cmd.title
        thinking = true
        missed = false
        path = []
        pending = nil
        opening = nil
        lastCommand = cmd
        let full = Task { await SmartGet.get(said: text, cmd) }
        Task {
            if let r = await SmartGet.resolve(said: text, cmd) {
                // the art first, so the next screen opens with it
                ImageStore.shared.prefetch(WatchArt.poster(r.item), WatchArt.backdrop(r.item))
                // the same name on several titles: ask which, before anything else
                if !r.alternatives.isEmpty {
                    full.cancel()
                    for alt in r.alternatives { ImageStore.shared.prefetch(WatchArt.poster(alt)) }
                    thinking = false
                    Haptic.tap()
                    path = [.choose([r.item] + r.alternatives)]
                    return
                }
                // the orb opens into the art, then the next screen takes over
                _ = await ImageStore.shared.load(WatchArt.backdrop(r.item))
                withAnimation(.timingCurve(0.3, 0, 0.1, 1, duration: 0.55)) { opening = r.item; thinking = false }
                Haptic.tap()
                try? await Task.sleep(for: .milliseconds(480))
                defer { Task { try? await Task.sleep(for: .milliseconds(700)); opening = nil } }
                if r.needsSeason { full.cancel(); path = [.show(r.item)]; return }
                let pick = SourcePick(item: r.item, season: r.season, episode: r.episode, wholeSeries: r.wholeSeries)
                pending = (pick, full)
                // a season but no episode: ask with the Crown, the whole season first (already loading)
                if let season = r.season, r.episode == nil, !r.wholeSeries {
                    path = [.episodes(r.item, season: season, count: r.episodeCount)]
                } else {
                    path = [.sources(pick)]
                }
                return
            }
            full.cancel()
            await runLocally(cmd)
        }
    }

    /// The old way, when the server cannot place the words: search TMDB here and rank.
    private func runLocally(_ cmd: VoiceCommand) async {
        let found = (try? await APIService.shared.searchAll(query: cmd.title)) ?? []
        let ranked = rank(found, for: cmd)
        results[cmd.title] = ranked
        thinking = false
        guard let top = ranked.first else { missed = true; Haptic.fail(); return }
        Haptic.tap()
        path = confident(top, cmd, ranked) ? route(top, cmd) : [.results(cmd.title)]
    }

    /// A title picked from the chooser: on to its season, episode or sources, as asked.
    func chose(_ item: MediaItem) {
        Haptic.tap()
        path = route(item, lastCommand ?? VoiceCommand(title: item.title))
    }

    /// Takes the prefetched Smart Get for this screen, once.
    func takePending(for pick: SourcePick) -> Task<SmartGetResult?, Never>? {
        guard let p = pending, p.pick == pick else { return nil }
        pending = nil
        return p.task
    }

    /// The screens a confident match opens straight into.
    func route(_ item: MediaItem, _ cmd: VoiceCommand) -> [WatchRoute] {
        guard item.isShow else { return [.sources(SourcePick(item: item))] }
        if let season = cmd.season, cmd.episode == nil, !cmd.wholeSeries { return [.episodes(item, season: season, count: nil)] }
        if cmd.season != nil || cmd.wholeSeries {
            return [.sources(SourcePick(item: item, season: cmd.season, episode: cmd.episode, wholeSeries: cmd.wholeSeries))]
        }
        return [.show(item)]
    }

    private func norm(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "[^a-z0-9 ]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "^the ", with: "", options: .regularExpression)
    }

    /// Exact title matches first, then shows when a season was asked for, then popularity.
    private func rank(_ items: [MediaItem], for cmd: VoiceCommand) -> [MediaItem] {
        let q = norm(cmd.title)
        func score(_ m: MediaItem) -> Double {
            var s = m.underlyingMedia.voteAverage / 10
            let t = norm(m.title)
            if t == q { s += 3 } else if t.hasPrefix(q) { s += 1.5 } else if t.contains(q) { s += 0.8 }
            if (cmd.season != nil || cmd.wholeSeries) && m.isShow { s += 2 }
            if m.underlyingMedia.posterPath == nil { s -= 1 }
            return s
        }
        return items.sorted { score($0) > score($1) }
    }

    private func confident(_ top: MediaItem, _ cmd: VoiceCommand, _ all: [MediaItem]) -> Bool {
        let q = norm(cmd.title)
        let exact = all.filter { norm($0.title) == q }
        if exact.count == 1 { return true }
        if exact.count > 1, cmd.season != nil || cmd.wholeSeries { return exact.filter(\.isShow).count == 1 }
        return all.count == 1
    }
}

enum Haptic {
    static func tap() { WKInterfaceDevice.current().play(.click) }
    static func success() { WKInterfaceDevice.current().play(.success) }
    static func fail() { WKInterfaceDevice.current().play(.failure) }
    static func start() { WKInterfaceDevice.current().play(.start) }
}
