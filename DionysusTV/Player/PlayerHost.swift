import SwiftUI
import AVKit
import ImageIO
import Combine
import AetherEngine

/// What to play: a title and, for a show, the episode. Resume position comes from watch state.
struct PlayRequest: Identifiable, Hashable {
    var id: String { "\(item.key)-\(season ?? 0)-\(episode ?? 0)" }
    let item: MediaItem
    let season: Int?
    let episode: Int?
    /// A source chosen on the title page: it plays first, ahead of the recommended pick.
    var source: String? = nil
    /// Where to start, when the player is rebuilt on return (the server's position otherwise).
    var startAt: Double? = nil
    /// Rebuilt on return to the app: land paused at the spot (tvOS had paused it on the way out).
    var startPaused = false
}

/// One playback: resolve, the engine, the language rule, sync. Publishes only what changes rarely (tracks, the
/// phase); the clock goes straight into the dots model, never through SwiftUI state.
@MainActor
final class PlaySession: ObservableObject {
    enum Phase: Equatable { case resolving, playing, failed(String) }
    @Published var phase: Phase = .resolving
    @Published var request: PlayRequest
    @Published var audio: [TrackInfo] = []
    @Published var subs: [TrackInfo] = []
    @Published var activeAudio: Int?
    @Published var activeSub: Int?
    /// An OpenSubtitles file in use, by its release name.
    @Published var sidecar: String?
    @Published var chapters: [ChapterInfo] = []
    @Published var waiting = false
    @Published var episodes: [Episode] = []
    @Published var facts: [String] = []
    @Published var episode: Episode?
    @Published var ambientTop: [Color] = []
    @Published var ambientBottom: [Color] = []
    @Published var band: Double = 0

    // the engine only fails to start when FFmpeg is missing from the build, which the build itself rules out
    let engine = try! AetherEngine()
    let dots: PlayDots
    /// The engine's pictures of moments, fetched in the background and kept: the scrub preview and the chapters.
    let thumbs: ThumbStore
    private(set) var resolved: PlayResolve.Resolved?
    /// A chapter's picture: a little way in (its first frame is often black).
    nonisolated static func stillTime(_ c: ChapterInfo) -> Double { c.startSeconds + min(30, max(5, c.durationSeconds * 0.15)) }
    /// The film's collection, for the key that lists episodes on a show.
    @Published var collection: [Movie] = []
    /// Whether the Picture in Picture window can really open now (the key shows only then).
    @Published var pipPossible = false
    /// Play/Pause pressed while it was still loading or seeking: applied once it plays.
    var wantsPause = false
    /// A seek the engine has not answered yet: the wait ring shows at once, not when the engine says it buffers.
    @Published var seekingTo: Double?
    /// Reopening the stream in place after a trip away.
    @Published var reloading = false
    private var primed = false
    /// Lengths seen this run, by title, for a rebuilt player.
    static var lengths: [String: Double] = [:]
    private var engineLength: Double { Self.lengths[request.id] ?? 0 }
    /// Loaded and filling, before the dots land: nothing plays yet.
    private var gating = false
    /// When the dots landed: a short hiccup right after is not shown as a second loading ring.
    private(set) var landedAt = Date.distantFuture
    /// The last real position (never the 0 of a torn-down engine).
    private(set) var lastGood = 0.0
    /// The pick the player opened with: marked in the quality list.
    private(set) var recommended: String?
    private var lang = PlayLang.Facts(language: "en", imdb: nil)
    private var sync: PlaySync
    private var bag = Set<AnyCancellable>()
    private var ambientTask: Task<Void, Never>?
    let aligner: SubtitleAligner = ServerAligner()

    init(_ r: PlayRequest, origin: [CGPoint]) {
        request = r; sync = PlaySync(req: r); dots = PlayDots(origin: origin)
        thumbs = ThumbStore(engine: engine, key: r.item.key + "-" + String(r.season ?? 0) + "-" + String(r.episode ?? 0))
        thumbs.busy = { [weak self] in guard let self else { return false }; return self.waiting || self.engine.state == .seeking || self.engine.state == .loading || self.seekingTo != nil }
        engine.retainsVideoPipelineWhenBackgrounded = true
        // the screen mounts the bare layer itself (AE#1110: activate audio on the native path too)
        engine.nativeAudioSessionActivationEnabled = true
    }

    func start() async {
        Stall.watch()
        if bag.isEmpty { observe() }
        // the player's accent is the art's (resolved on the page already; here only if it was not)
        if Accent.cachedArt(request.item) == nil { dots.accent = await Accent.ofArt(request.item) }
        sync.onCommand = { [weak self] c in self?.command(c) }
        sync.connect()
        loadEpisodeInfo()
        async let facts = PlayLang.facts(for: request.item)
        async let resume = sync.resumePosition()
        do {
            let r = try await PlayResolve.run(request) { [weak self] p in self?.dots.progress = p }
            resolved = r
            recommended = r.chosen.magnet
            lang = await facts
            guard let url = URL(string: r.stream.download) else { throw PlayError.noSources }
            thumbs.streamURL = url
            let saved = await resume
            let at = request.startAt ?? saved
            if let at, at > 0 { dots.engineTime = at; dots.playhead = at }
            // the length is known from the last time: the bar is drawn filled to the spot from the start
            if dots.duration == 0, let len = sync.savedLength ?? (request.startAt != nil && engineLength > 0 ? engineLength : nil) { dots.duration = len }
            gating = true
            try await engine.load(url: url, startPosition: at)
            await preroll(paused: request.startPaused)
            streamFacts()
            began()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// In only when it really plays: behind the ring it runs muted and unseen until it has played smoothly for a
    /// moment, so it never lands into a second wait (Adam, 2026-12-13). A paused stream does not fill at all
    /// (measured: 0 s buffered after 3.5 s), so waiting while paused could not work. Up to 25 s.
    func preroll(paused: Bool) async {
        gating = true
        let vol = engine.volume
        engine.volume = 0
        engine.play()
        dots.progress = 0.88
        let t0 = Date(), from = dots.engineTime
        var smooth: Date?
        thumbs.hold = true
        defer { thumbs.hold = false }
        while Date().timeIntervalSince(t0) < 25 {
            let ran = dots.engineTime - from
            dots.progress = 0.88 + 0.12 * min(1, max(0, ran) / 1.5)
            if engine.state == .playing, !engine.isBuffering, ran > 0.3 { smooth = smooth ?? Date() } else { smooth = nil }
            if let s = smooth, Date().timeIntervalSince(s) > 1.0, ran >= 1.5 { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        log("ready: ran \(String(format: "%.1f", dots.engineTime - from)) s smoothly, \(String(format: "%.1f", dots.bufferAhead)) s ahead, after \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
        if paused || wantsPause { wantsPause = false; engine.pause() }
        engine.volume = vol
        dots.progress = 1
        gating = false
    }

    /// The picture is up and it can play: the dots land, and everything that waits on playback starts.
    func began() {
        guard phase == .resolving else { return }
        phase = .playing
        landedAt = Date()
        log("landed: playhead \(Int(dots.playhead)) s, engine \(Int(dots.engineTime)) s, length \(Int(dots.duration)) s (saved \(Int(sync.savedLength ?? 0)) s)")
        dots.ready()
                Task { await applyLanguageRule() }
                startAmbient()
                if engine.duration > 0 { primed = true }
                thumbs.prime(duration: engine.duration, chapters: chapters.map(\.startSeconds), around: dots.engineTime)
                PiPKeeper.shared.prepare(self)
                Task { await loadSubOffers() }
                log("playing: native layer \(engine.nativePlayerLayer != nil), audio \(audio.count), subs \(subs.count)")
    }

    private func observe() {
        engine.clock.$currentTime.sink { [weak self] t in
            guard let self else { return }
            self.dots.engineTime = t
            if t > 1, self.engine.state == .playing || self.engine.state == .paused { self.lastGood = t }
            // loaded ahead: the furthest end of any resident range that starts at or just past the playhead
            self.dots.bufferAhead = max(0, (self.engine.residentRanges.filter { $0.lowerBound <= t + 2 && $0.upperBound > t }.map(\.upperBound).max() ?? t) - t)
            self.sync.update(position: t, duration: self.engine.duration, playing: self.engine.state == .playing)
        }.store(in: &bag)
        engine.$duration.sink { [weak self] d in
            guard let self, d > 0 else { return }
            let first = self.dots.duration == 0
            Self.lengths[self.request.id] = d
            self.dots.duration = d
            if first, self.dots.playhead > 1 { self.dots.fillIn() }
            // the length arrives after "playing": only now can the background fill be laid out (it never was before)
            if self.phase == .playing, !self.primed { self.primed = true; self.thumbs.prime(duration: d, chapters: self.chapters.map(\.startSeconds), around: self.dots.engineTime) }
        }.store(in: &bag)
        engine.$state.sink { [weak self] s in
            guard let self else { return }
            if s == .playing, self.phase == .resolving, !self.gating { self.began() }
            if s == .playing, self.wantsPause, !self.gating { self.wantsPause = false; self.engine.pause() }
            self.dots.playing = s == .playing
            self.dots.paused = s == .paused
        }.store(in: &bag)
        engine.$isBuffering.sink { [weak self] b in self?.waiting = b }.store(in: &bag)
        engine.$audioTracks.sink { [weak self] in self?.audio = $0 }.store(in: &bag)
        engine.$subtitleTracks.sink { [weak self] in self?.subs = $0 }.store(in: &bag)
        engine.$activeAudioTrackIndex.sink { [weak self] in self?.activeAudio = $0 }.store(in: &bag)
        engine.$activeSubtitleTrackIndex.sink { [weak self] in self?.activeSub = $0 }.store(in: &bag)
        engine.$mediaChapters.sink { [weak self] c in
            guard let self else { return }
            self.chapters = c; self.dots.chapterTimes = c.map(\.startSeconds)
            // the chapter stills are wanted first
            self.thumbs.first(c.map(PlaySession.stillTime))
        }.store(in: &bag)
        // the stream tags follow what the engine actually reads (it learns the size after the first frames)
        engine.$sourceVideoHeight.removeDuplicates().sink { [weak self] h in
            guard let self else { return }
            let w = Int(self.engine.sourceVideoWidth)
            // by width: a scope 4K film is 3840 wide but about 1600 tall (it read "1080p")
            self.liveQuality = w >= 3000 ? "4K" : w >= 1800 ? "1080p" : w >= 1200 ? "720p" : h > 0 ? "\(h)p" : (self.resolved.map { Self.label($0.chosen) } ?? "")
            self.streamFacts()
        }.store(in: &bag)
        engine.$sourceVideoWidth.combineLatest(engine.$sourceVideoHeight).sink { [weak self] w, h in
            guard w > 0, h > 0 else { return }
            // a picture wider than the screen leaves bars: Ambient lights them
            self?.band = max(0, (PH - PW * Double(h) / Double(w)) / 2)
        }.store(in: &bag)
    }

    /// Adam's rule (2026-12-12): the original language's audio, always with full English subtitles (never forced,
    /// plain over SDH). None in the file: OpenSubtitles, matched to this release when it can be.
    func applyLanguageRule() async {
        let original = lang.language
        let wanted = audio.filter { PlayLang.same($0.language, original) && !$0.isCommentary }
        if let current = audio.first(where: { $0.id == activeAudio }), !PlayLang.same(current.language, original),
           let best = wanted.max(by: { ($0.channels, $0.isAtmos ? 1 : 0) < ($1.channels, $1.isAtmos ? 1 : 0) }) {
            engine.selectAudioTrack(index: best.id)
        }
        let english = subs.filter { PlayLang.same($0.language, "en") && !$0.isForced }
        if let t = english.first(where: { !$0.isHearingImpaired }) ?? english.first {
            engine.selectSubtitleTrack(index: t.id)
        } else {
            await getMoreSubtitles()
        }
    }

    /// English subtitles from OpenSubtitles, listed ahead so the menu can offer them; nil while searching.
    @Published var subOffers: [PlaySubs.Offer]?
    @Published var subPicked: Int?
    @Published var subFetching: Int?
    func loadSubOffers() async {
        guard subOffers == nil, let r = resolved, let url = URL(string: r.stream.download) else { return }
        subOffers = await PlaySubs.offers(item: request.item, imdb: lang.imdb, season: request.season, episode: request.episode, stream: url, size: r.stream.filesize)
        log("subs: \(subOffers?.count ?? 0) on OpenSubtitles")
    }
    func pick(_ o: PlaySubs.Offer) async {
        subFetching = o.id
        defer { subFetching = nil }
        guard let u = await PlaySubs.fetch(o) else { log("subs: download refused"); return }
        engine.selectSidecarSubtitle(url: u)
        sidecar = o.release; subPicked = o.id
    }
    func getMoreSubtitles() async {
        guard let r = resolved, let url = URL(string: r.stream.download) else { return }
        if let s = await PlaySubs.find(item: request.item, imdb: lang.imdb, season: request.season, episode: request.episode, stream: url, size: r.stream.filesize) {
            engine.selectSidecarSubtitle(url: s.url)
            sidecar = s.release
        }
    }

    func autoTime() async -> Double? {
        guard let r = resolved, let url = URL(string: r.stream.download) else { return nil }
        return await aligner.offset(stream: url, subtitle: nil)
    }

    /// The qualities on offer: one per resolution and type (the best-cached first), the current one included.
    var qualities: [PlayResolve.Candidate] {
        guard let r = resolved else { return [] }
        var seen = Set<String>(), out: [PlayResolve.Candidate] = []
        for c in [r.chosen] + r.candidates.filter(\.cached) {
            let k = Self.label(c)
            if seen.insert(k).inserted { out.append(c) }
            if out.count >= 6 { break }
        }
        return out
    }
    static func label(_ c: PlayResolve.Candidate) -> String {
        let n = (c.quality ?? "") + " " + c.name
        let res = n.range(of: #"2160|4K|UHD"#, options: [.regularExpression, .caseInsensitive]) != nil ? "4K"
            : n.range(of: "1080", options: .caseInsensitive) != nil ? "1080p" : n.range(of: "720", options: .caseInsensitive) != nil ? "720p" : "SD"
        var bits = [res]
        if n.range(of: #"\bDV\b|Dolby.?Vision"#, options: [.regularExpression, .caseInsensitive]) != nil { bits.append("DV") }
        else if n.range(of: "HDR", options: .caseInsensitive) != nil { bits.append("HDR") }
        if n.range(of: "REMUX", options: .caseInsensitive) != nil { bits.append("REMUX") }
        else if n.range(of: #"WEB.?DL|WEBRip"#, options: [.regularExpression, .caseInsensitive]) != nil { bits.append("WEB") }
        else if n.range(of: #"BluRay|BDRip"#, options: [.regularExpression, .caseInsensitive]) != nil { bits.append("BluRay") }
        return bits.joined(separator: " · ")
    }
    var currentMagnet: String? { resolved?.chosen.magnet }
    /// What is really on screen, from the engine (a release name can claim 4K and carry 1080p).
    @Published var liveQuality = ""

    /// The same moment, another quality.
    /// Another copy at the same moment (Adam, 2026-12-13): two releases rarely start together (a WEB-DL measured 7.8 s
    /// off the 4K Blu-ray), so the server listens to both and says where they line up. The current copy keeps
    /// playing while it measures; the new one then opens at the matching moment, not the same clock time.
    private static var offsets: [String: Double] = [:]
    func switchTo(_ alt: PlayResolve.Candidate) async {
        guard let r = resolved, alt.magnet != r.chosen.magnet, let from = URL(string: r.stream.download) else { return }
        let t0 = Date()
        // the bar becomes the loading ring at once (as for another episode), and lands again when the new copy plays
        let at = dots.engineTime, length = dots.duration, wasPlaying = engine.state == .playing
        engine.pause()
        dots.regather()
        dots.duration = length; dots.progress = 0.1
        phase = .resolving
        // the picked copy first, then the other ready copies of the same quality, until one really opens
        let same = [alt] + r.candidates.filter { $0.cached && $0.magnet != alt.magnet && $0.magnet != r.chosen.magnet && Self.label($0) == Self.label(alt) }
        var opened: (PlayResolve.Candidate, PlayRD.Stream)?
        for c in same.prefix(4) {
            if let st = try? await PlayResolve.open(c, match: r.match) { opened = (c, st); break }
            log("quality: \(c.name.prefix(50)) would not open")
        }
        guard let (alt, s) = opened, let url = URL(string: s.download) else {
            log("quality: no copy of \(Self.label(alt)) opened")
            // back to the copy it was on, where it was
            dots.engineTime = at; dots.playhead = at
            try? await engine.load(url: from, startPosition: at)
            dots.progress = 1; await preroll(paused: !wasPlaying); began(); return
        }
        dots.progress = 0.4
        let pair = r.chosen.magnet + ">" + alt.magnet
        var offset = Self.offsets[pair]
        if offset == nil, let o = await Self.align(from: from, to: url, at: at, lang: lang.language) {
            offset = o; Self.offsets[pair] = o; Self.offsets[alt.magnet + ">" + r.chosen.magnet] = -o
        }
        let target = max(0, at + (offset ?? 0))
        log("quality: offset \(offset.map { String(format: "%+.2f", $0) } ?? "none") s, measured in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, opening at \(Int(target)) s")
        dots.progress = 0.7
        resolved = PlayResolve.Resolved(stream: s, chosen: alt, match: r.match, candidates: r.candidates)
        // each copy keeps its own pictures (its moments sit a little apart)
        let btih = alt.magnet.range(of: #"btih:([A-Za-z0-9]{8})"#, options: .regularExpression).map { String(alt.magnet[$0].dropFirst(5)) } ?? "alt"
        thumbs.reset(); thumbs.open(request.item.key + "-" + String(request.season ?? 0) + "-" + String(request.episode ?? 0) + "-" + btih)
        thumbs.streamURL = url
        dots.engineTime = target; dots.playhead = target
        try? await engine.load(url: url, startPosition: target)
        if abs(engine.clock.currentTime - target) > 1.5 { await engine.seek(to: target, exact: true) }
        await preroll(paused: !wasPlaying)
        streamFacts()
        began()
        log("quality: switched in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, now at \(Int(engine.clock.currentTime)) s")
    }

    /// The server's alignment: seconds to add to the playing copy's time to reach the same moment in the other.
    private static func align(from: URL, to: URL, at: Double, lang: String) async -> Double? {
        guard let u = URL(string: "https://dionysus-server-py-production.up.railway.app/api/v1/align") else { return nil }
        var q = URLRequest(url: u, timeoutInterval: 30)
        q.httpMethod = "POST"
        q.setValue("Bearer \(Secrets.syncToken)", forHTTPHeaderField: "Authorization")
        q.setValue("application/json", forHTTPHeaderField: "Content-Type")
        q.httpBody = try? JSONSerialization.data(withJSONObject: ["from_url": from.absoluteString, "to_url": to.absoluteString, "at": at, "lang": lang])
        guard let (d, _) = try? await URLSession.shared.data(for: q),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { log("quality: align unreachable"); return nil }
        log("quality: align says \(j["offset_s"] ?? "?") (\(j["confidence"] ?? "?"), \(j["took_s"] ?? "?") s)")
        guard (j["confidence"] as? String) != "none" else { return nil }
        return j["offset_s"] as? Double
    }

    /// The same moment, the other quality (1080p and 4K).
    func switchQuality() async {
        guard let r = resolved, let alt = PlayResolve.other(than: r.chosen, in: r.candidates) else { return }
        await switchTo(alt)
    }

    private func unusedSwitch() async {
        guard let r = resolved, let alt = PlayResolve.other(than: r.chosen, in: r.candidates) else { return }
        let at = dots.engineTime
        waiting = true
        defer { waiting = false }
        guard let s = try? await PlayResolve.open(alt, match: r.match), let url = URL(string: s.download) else { return }
        resolved = PlayResolve.Resolved(stream: s, chosen: alt, match: r.match, candidates: r.candidates)
        try? await engine.load(url: url, startPosition: at)
        engine.play()
        streamFacts()
    }
    private static func is4K(_ c: PlayResolve.Candidate) -> Bool {
        (c.quality ?? c.name).range(of: #"2160|4K|UHD"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    var hasOtherQuality: Bool { resolved.flatMap { PlayResolve.other(than: $0.chosen, in: $0.candidates) } != nil }
    var quality: String { resolved.map { Self.is4K($0.chosen) ? "4K" : "1080p" } ?? "" }

    /// Another episode of the same season, from the Episodes key or a Next command.
    struct Season: Identifiable { let number: Int; let episodes: [Episode]; var id: Int { number } }
    @Published var seasons: [Season] = []
    func play(episode n: Int, season: Int? = nil) {
        guard request.item.isShow else { return }
        stop()
        dots.regather()
        thumbs.reset()
        subOffers = nil; subPicked = nil; sidecar = nil
        request = PlayRequest(item: request.item, season: season ?? request.season, episode: n)
        thumbs.open(request.item.key + "-" + String(request.season ?? 0) + "-" + String(request.episode ?? 0))
        primed = false
        sync = PlaySync(req: request)
        phase = .resolving
        resolved = nil
        Task { await start() }
    }

    /// Another film of the collection.
    func play(movie m: Movie) {
        stop()
        dots.regather()
        request = PlayRequest(item: .movie(m), season: nil, episode: nil)
        thumbs.reset(); thumbs.open(request.item.key + "-0-0"); primed = false
        subOffers = nil; subPicked = nil; sidecar = nil
        Task { dots.accent = await Accent.ofArt(request.item) }
        sync = PlaySync(req: request)
        phase = .resolving
        resolved = nil
        Task { await start() }
    }

    /// Back after a while away: if the engine let go of the stream, open it again where it was.
    /// Where it was and whether it played when the app went to the background.
    private var away: (at: Double, playing: Bool, since: Date)?
    func leftApp() {
        guard phase == .playing else { return }
        away = (lastGood, engine.state == .playing || dots.playAfterSeek || !wantsPause && engine.state != .paused, Date())
        sync.update(position: lastGood, duration: engine.duration, playing: false, force: true)
        log("left app at \(Int(dots.engineTime)) s, state \(engine.state)")
    }
    /// Back in the app. After a short trip it carries on; after a long one the player is rebuilt fresh at the saved
    /// spot (the engine still said "paused" after five minutes away, but its connection and focus were gone).
    enum Return { case fine, rebuild(PlayRequest) }
    func recover() async -> Return {
        guard phase == .playing, let r = resolved, let a = away else { return .fine }
        away = nil
        let gone = Date().timeIntervalSince(a.since)
        log("back after \(Int(gone)) s, state \(engine.state), error \(String(describing: engine.errorInfo))")
        // the window kept it alive: nothing to do
        if PiPKeeper.shared.holds(self) { return .fine }
        // Stay in the player (Adam, 2026-12-13: no trip back through the loading screen): the picture, the bar and
        // the keys stay; only the wait ring shows while the stream is opened again at the same spot. The engine
        // still says "paused" after a trip away even when its pipeline is gone, so it is always reloaded.
        let at = a.at
        reloading = true
        defer { reloading = false }
        let t0 = Date()
        var url = URL(string: r.stream.download)
        // the link may have lapsed: ask Real-Debrid again
        if (try? await engine.load(url: url!, startPosition: at)) == nil,
           let s = try? await PlayResolve.open(r.chosen, match: r.match) {
            url = URL(string: s.download)
            thumbs.reset(); thumbs.streamURL = url
            try? await engine.load(url: url!, startPosition: at)
        }
        if a.playing { engine.play() } else { engine.pause() }
        dots.engineTime = at; dots.playhead = at
        log("reloaded in place at \(Int(at)) s in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, state \(engine.state)")
        return .fine
    }

    func stop() {
        sync.update(position: dots.engineTime, duration: engine.duration, playing: false, force: true, final: true)
        sync.close()
        ambientTask?.cancel()
        engine.stop()
    }

    private func command(_ c: [String: Any]) {
        switch c["action"] as? String {
        case "play": engine.play()
        case "pause": engine.pause()
        case "seek": if let p = c["position_s"] as? Double { Task { await engine.seek(to: p) } }
        case "skip": if let o = c["offset_s"] as? Double { Task { await engine.seek(to: max(0, dots.engineTime + o)) } }
        case "next": if let e = request.episode { play(episode: e + 1) }
        case "previous": if let e = request.episode, e > 1 { play(episode: e - 1) }
        case "select_audio": if let a = c["audio"] as? String, let i = Int(a) { engine.selectAudioTrack(index: i) }
        case "select_subtitle":
            if let s = c["subtitle"] as? String { if s == "off" { engine.clearSubtitle() } else if let i = Int(s) { engine.selectSubtitleTrack(index: i) } }
        case "switch_source": Task { await switchQuality() }
        default: break
        }
    }

    private func loadEpisodeInfo() {
        if !request.item.isShow {
            Task {
                let key = SettingsManager.shared.tmdbApiKey
                guard let u = URL(string: "https://api.themoviedb.org/3/movie/\(request.item.id)?api_key=\(key)"),
                      let (d, _) = try? await URLSession.shared.data(from: u),
                      let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let c = (j["belongs_to_collection"] as? [String: Any])?["id"] as? Int,
                      let detail = try? await APIService.shared.fetchCollection(id: c) else { return }
                collection = detail.parts.sorted { ($0.releaseDate ?? "") < ($1.releaseDate ?? "") }
            }
            return
        }
        guard let s = request.season else { return }
        Task {
            let eps = (try? await APIService.shared.fetchSeasonDetails(tvShowId: request.item.id, seasonNumber: s).episodes) ?? []
            episodes = eps
            episode = eps.first { $0.episodeNumber == request.episode }
            guard seasons.isEmpty else { return }
            // every season, for the episode key: this one first, so the menu opens on it
            let key = SettingsManager.shared.tmdbApiKey
            var n = s
            if let u = URL(string: "https://api.themoviedb.org/3/tv/\(request.item.id)?api_key=\(key)"),
               let (d, _) = try? await URLSession.shared.data(from: u),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { n = max(s, j["number_of_seasons"] as? Int ?? s) }
            var all: [(Int, [Episode])] = [(s, eps)]
            for k in 1...max(1, n) where k != s {
                if let e = try? await APIService.shared.fetchSeasonDetails(tvShowId: request.item.id, seasonNumber: k).episodes, !e.isEmpty { all.append((k, e)) }
            }
            seasons = all.sorted { $0.0 < $1.0 }.map { Season(number: $0.0, episodes: $0.1) }
            log("episodes: \(seasons.count) seasons for the episode key")
        }
    }

    /// The stream as tags, from the engine itself.
    private func streamFacts() {
        var f: [String] = []
        let h = Int(engine.sourceVideoHeight), w = Int(engine.sourceVideoWidth)
        if w > 0 { f.append(w >= 3000 ? "2160p" : w >= 1800 ? "1080p" : w >= 1200 ? "720p" : "\(h)p") }
        let fmt = "\(engine.sourceVideoFormat)".lowercased()
        if fmt.contains("dolby") { f.append(engine.sourceDVProfile.map { "Dolby Vision P\($0)" } ?? "Dolby Vision") }
        else if fmt.contains("hdr10") { f.append("HDR10") } else if fmt.contains("hlg") { f.append("HLG") }
        if let c = engine.sourceVideoCodecName { f.append(c.uppercased()) }
        if let fps = engine.sourceVideoFrameRate { f.append(String(format: "%.3g fps", fps)) }
        if engine.sourceVideoBitrate > 0 { f.append(String(format: "%.1f Mb/s", Double(engine.sourceVideoBitrate) / 1_000_000)) }
        if let a = audio.first(where: { $0.id == activeAudio }) { f.append(PlayerTracks.audioLine(a)) }
        if let n = resolved?.chosen.size { f.append(n) }
        facts = f
    }

    /// Ambient (v1.5 item 7): every few seconds, the edge colours of what is on screen, from the engine's own
    /// thumbnail of the current moment.
    private func startAmbient() {
        ambientTask?.cancel()
        ambientTask = Task {
            while !Task.isCancelled {
                if band > 20, let cg = thumbs.near(dots.engineTime) {
                    let e = Self.edges(cg)
                    withAnimation(.smooth(duration: 0.45)) { ambientTop = e.0; ambientBottom = e.1 }
                }
                try? await Task.sleep(for: .seconds(2.5))
            }
        }
    }

    static func edges(_ cg: CGImage) -> ([Color], [Color]) {
        let w = 24, h = 12, bpr = w * 4
        var px = [UInt8](repeating: 0, count: h * bpr)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bpr, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return ([], []) }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        func row(_ y: Int) -> [Color] { (0..<w).map { x in let i = (y * w + x) * 4; return Color(red: Double(px[i]) / 255, green: Double(px[i + 1]) / 255, blue: Double(px[i + 2]) / 255) } }
        return (row(h - 1), row(0))
    }
}

enum PlayerTracks {
    static func audioLine(_ t: TrackInfo) -> String {
        var s = [codecName(t.codec)]
        if t.isAtmos { s.append("Atmos") } else if t.isDTSX { s.append("DTS:X") }
        if t.channels > 0 { s.append(t.channels == 8 ? "7.1" : t.channels == 6 ? "5.1" : t.channels == 2 ? "2.0" : t.channels == 1 ? "Mono" : "\(t.channels)ch") }
        return s.joined(separator: " ")
    }
    static func codecName(_ c: String) -> String {
        ["truehd": "TrueHD", "eac3": "Dolby Digital+", "ac3": "Dolby Digital", "dts": "DTS", "aac": "AAC", "flac": "FLAC", "opus": "Opus",
         "subrip": "SRT", "ass": "ASS", "ssa": "SSA", "hdmv_pgs_subtitle": "PGS", "dvd_subtitle": "VobSub", "mov_text": "TX3G", "webvtt": "WebVTT"][c] ?? c.uppercased()
    }
    static func audio(_ t: TrackInfo) -> Track {
        var sub = audioLine(t)
        if t.isDefault { sub += " · Default" }
        if t.isCommentary { sub = "Commentary · " + sub }
        var detail = [audioLine(t)]
        if t.bitrate > 0 { detail.append(t.bitrate >= 1_000_000 ? String(format: "%.1f Mb/s", Double(t.bitrate) / 1e6) : "\(t.bitrate / 1000) kb/s") }
        if !t.name.isEmpty { detail.append(t.name) }
        return Track(title: PlayLang.name(t.language), sub: sub, detail: detail.joined(separator: " · "))
    }
    static func sub(_ t: TrackInfo) -> Track {
        if t.isForced { return Track(title: PlayLang.name(t.language), sub: "Forced · Skipped", detail: "", skipped: true) }
        var bits = [codecName(t.codec), "Embedded"]
        if t.isHearingImpaired { bits.insert("SDH", at: 0) }
        return Track(title: PlayLang.name(t.language) + (t.isHearingImpaired ? " (SDH)" : ""), sub: bits.joined(separator: " · "),
                     detail: ([codecName(t.codec)] + (t.name.isEmpty ? [] : [t.name])).joined(separator: " · "))
    }
}

/// A track: what it is, how it is carried, and the read-out for the detail line.
struct Track { let title: String, sub: String, detail: String; var skipped = false }
/// An option shows its name and value; a click moves it to the next value.
struct Option { let name: String, value: String; var lit = false; let next: () -> Void }

/// The player screen (spec v1.5): the picture, the dots, the title, the glass keys, the C2 sheet.
/// Laid out in 1920×1080 design points and scaled to the screen.
struct PlayerHost: View {
    @StateObject private var session: PlaySession
    @State private var controlsShown = false
    @FocusState private var keyFocus: Int?
    @State private var sheetOpen = false
    @State private var tab = 0
    @State private var tabDir = 1
    @FocusState private var sheetFocus: SheetFocus?
    @State private var picks = Picks()
    @State private var editing: Timing?
    @State private var syncing = false
    @State private var picOn = false
    @State private var leaving = false
    /// Only the bar itself hides on its own: a focused key or an open menu (subtitles, audio) keeps everything up.
    @State private var barHasFocus = true
    /// The key whose menu is open (focus went into the system menu), so closing it lands back on that key.
    @State private var menuFrom: Int?
    @State private var menuAt = Date.distantPast
    /// Type and keys: the title's (logo) colour, resolved on the page before Play. Dots stay on session.dots.accent (art).
    private var titleTint: Color { Accent.cached(session.request.item) ?? session.dots.accent }

    @State private var backdrop = 0.0

    let close: () -> Void
    /// Replaces this player with a fresh one for the request (a long time away).
    var rebuild: (PlayRequest) -> Void = { _ in }
    @EnvironmentObject private var router: TVRouter
    @Environment(\.scenePhase) private var phase

    init(request: PlayRequest, origin: [CGPoint] = [], close: @escaping () -> Void, rebuild: @escaping (PlayRequest) -> Void = { _ in }) {
        self.rebuild = rebuild
        // back from Picture in Picture: the same session, still playing
        let held = PiPKeeper.shared.take(request)
        let s = held ?? PlaySession(request, origin: origin)
        // the accent the page and the card already showed (resolved before the player opened)
        if let a = Accent.cachedArt(request.item) { s.dots.accent = a }
        _session = StateObject(wrappedValue: s)
        self.close = close
    }

    private var dots: PlayDots { session.dots }

    var body: some View {
        GeometryReader { geo in
            let k = min(geo.size.width / PW, geo.size.height / PH)
            stage.frame(width: PW, height: PH).scaleEffect(k, anchor: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        // the page lets go of everything but its dots: the black comes up over it (v1.4 item 2)
        .background(Color.black.opacity(backdrop).ignoresSafeArea())
        .onAppear { withAnimation(.smooth(duration: 0.7)) { backdrop = 1 } }
        .task {
            if PiPKeeper.shared.session === session {
                // restored from the window: straight to the picture
                PiPKeeper.shared.stop()
                withAnimation(.smooth(duration: 0.4)) { picOn = true }
                poke(); return
            }
            await session.start()
        }
        // back in the app after a while: reconnect if the stream was let go
        .onChange(of: phase) { _, p in
            switch p {
            case .background: session.leftApp()
            case .active: Task { if case .rebuild(let q) = await session.recover() { session.stop(); rebuild(q) } }
            default: break
            }
        }
        .task { await watchHide() }
        .task { await watchSeek() }
        .onChange(of: session.phase) { _, p in
            if p == .resolving {
                // another episode or film: the picture and keys go, the bar's dots become the loading ring again
                withAnimation(.smooth(duration: 0.4)) { picOn = false; controlsShown = false }
                dots.controlsOn = false
                return
            }
            guard p == .playing else { return }
            // the picture 0.45 s into the landing, the controls at 1.05 s, under the same dots
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(max(0, minHold - dots.t) + 0.45))
                withAnimation(.smooth(duration: 1.0)) { picOn = true }
                try? await Task.sleep(for: .seconds(0.6))
                poke()
            }
        }
        .onDisappear { if !PiPKeeper.shared.holds(session) { session.stop() } }
        .onExitCommand { leave() }
        // Play/Pause works wherever focus is, with the bar hidden too; pausing brings everything up
        .onPlayPauseCommand { playPause() }
        .environment(\.titleTint, titleTint)
    }

    private var stage: some View {
        ZStack(alignment: .topLeading) {
            picture
            SubtitleText(engine: session.engine, offset: Double(picks.subMs) / 1000, size: picks.subSize, colour: picks.subColour,
                         weight: picks.subWeight, edge: picks.subEdge, back: picks.subBack, position: picks.subPos, lift: controlsShown ? 160 : 0)
                .frame(width: PW, height: PH).allowsHitTesting(false)
                .opacity(picOn ? 1 : 0)
            TimelineView(.animation) { tl in
                let now = tl.date
                ZStack(alignment: .topLeading) {
                    Canvas(rendersAsynchronously: true) { ctx, _ in dots.advance(to: now); dots.draw(&ctx) }
                    scrubLabels
                    scrubPreview(now)
                }
                .frame(width: PW, height: PH)
            }
            .allowsHitTesting(false)
            titleBlock
            ScrubSurface(
                // as Infuse: while playing, a click skips 10 s and a swipe only shows the bar; scrubbing is for pause
                onPan: { dx, v in
                    guard paused else { poke(); return }
                    let boost = abs(v) > 1800 ? 3.0 : abs(v) > 900 ? 1.8 : 1.0
                    dots.seek(Double(dx) * 0.9 * boost); poke()
                },
                onArrow: { d in
                    if paused { dots.click(d, step: 10) }
                    else if session.engine.state == .playing { let to = max(0, dots.engineTime + Double(d) * 10); dots.skip(to: to); Task { session.seekingTo = to; await session.engine.seek(to: to); session.seekingTo = nil } }
                    poke()
                },
                onHold: { d in if paused { dots.hold(d) }; poke() },
                onPlayPause: { playPause() },
                onSelect: { tapCycle() },
                // a click: the bar first if it is hidden, then play/pause (a touch tap cycles the times instead)
                onClick: {
                    if !controlsShown && dots.scrubPos == nil { poke() } else { playPause() }
                },
                onMenu: {
                    // a held run slows a step at a time (3x, 2x, 1x), then Back returns to where you were
                    if dots.runLevel > 0 { dots.runLevel -= 1; dots.lastScrub = Date(); poke(); return true }
                    if dots.scrubPos != nil { cancelScrub(); poke(); return true }
                    leave(); return true
                },
                onDown: {
                    guard dots.landed else { return }
                    if dots.scrubPos != nil { cancelScrub() }
                    openSheet()
                },
                onFocus: { f in
                    let barHasFocusBefore = barHasFocus
                    barHasFocus = f
                    // a menu just closed and focus fell to the bar first: straight back to the key it came from
                    if f, let k = menuFrom, Date().timeIntervalSince(menuAt) < 30, controlsShown, !barHasFocusBefore { menuFrom = nil; keyFocus = k }
                    else if f { menuFrom = nil }
                })
                .frame(width: PW, height: 190)
                .offset(y: PH - 190)
                .disabled(sheetOpen)
            controls
            if sheetOpen { sheet.transition(.opacity.combined(with: .offset(y: 30))) }
            // once the picture has landed the page under it is hidden and its field stopped
            Color.clear.frame(width: 0, height: 0).task {
                while !dots.landed { try? await Task.sleep(for: .milliseconds(250)); if Task.isCancelled { return } }
                try? await Task.sleep(for: .milliseconds(600))
                if !leaving { router.pageAway = true }
            }
            #if DEBUG
            // -sheetCycle: open the sheet once playing and step through its tabs, logging dropped frames
            Color.clear.frame(width: 0, height: 0).task {
                guard ProcessInfo.processInfo.arguments.contains("-sheetCycle") else { return }
                while !dots.landed { try? await Task.sleep(for: .milliseconds(300)) }
                try? await Task.sleep(for: .seconds(3))
                Hitch.shared.start()
                Hitch.shared.label = "closed"
                try? await Task.sleep(for: .seconds(4))
                Hitch.shared.label = "open"; openSheet()
                try? await Task.sleep(for: .seconds(4))
                let only: [Int]? = { let a = ProcessInfo.processInfo.arguments; return a.firstIndex(of: "-sheetTabs").flatMap { $0 + 1 < a.count ? a[$0 + 1].split(separator: ",").compactMap { Int($0) } : nil } }()
                for round in 0..<(only == nil ? 3 : 2) {
                    for i in only ?? Array((0..<tabs.count)) + (0..<tabs.count).reversed() {
                        Hitch.shared.label = "switch r\(round)"
                        sheetFocus = .tab(i)
                        try? await Task.sleep(for: .milliseconds(1400))
                    }
                }
                Hitch.shared.label = "open idle"
                try? await Task.sleep(for: .seconds(4))
                Hitch.shared.flush(); log("hitch: done")
            }
            #endif
            Color.clear.frame(width: 0, height: 0).onChange(of: keyFocus) { old, f in
                dots.barFocused = f == nil
                if f == nil, old != nil { menuFrom = old; menuAt = Date() }
                if f != nil { menuFrom = nil }
            }
            if (session.waiting && Date().timeIntervalSince(session.landedAt) > 3 || session.seekingTo != nil || session.reloading) && session.phase == .playing { WaitRing(colour: dots.accent).frame(width: PW, height: PH) }
            if case .failed = session.phase { failed }
        }
        .frame(width: PW, height: PH, alignment: .topLeading)
    }

    // MARK: the picture

    private var picture: some View {
        ZStack {
            if picks.ambient, session.band > 20 {
                VStack(spacing: 0) {
                    bar(session.ambientTop, fadeDown: false)
                    Spacer()
                    bar(session.ambientBottom, fadeDown: true)
                }
                .frame(width: PW, height: PH)
                .opacity(picks.ambientLevel)
            }
            AetherPlayerSurface(engine: session.engine).frame(width: PW, height: PH)
        }
        .frame(width: PW, height: PH)
        .opacity(picOn ? (session.waiting ? 0.6 : 1) : 0)
        .animation(.smooth(duration: 0.4), value: session.waiting)
    }

    private func bar(_ colours: [Color], fadeDown: Bool) -> some View {
        LinearGradient(colors: colours.isEmpty ? [.black] : colours, startPoint: .leading, endPoint: .trailing)
            .frame(width: PW + 120, height: session.band + 10)
            .blur(radius: 28)
            .mask(LinearGradient(colors: [.black, .black.opacity(0.35), .clear], startPoint: fadeDown ? .top : .bottom, endPoint: fadeDown ? .bottom : .top))
            .frame(width: PW, height: session.band)
            .clipped()
    }

    private var failed: some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 54)).foregroundStyle(V1.ink3)
            Text(session.request.item.title).font(.system(size: 36, weight: .semibold)).foregroundStyle(V1.ink2)
        }
        .frame(width: PW, height: PH)
    }

    // MARK: the scrubber's words

    /// Scrubbing is for a real pause only: not while it loads, seeks or waits (it would start playing under the scrub).
    private var paused: Bool { session.engine.state == .paused && session.phase == .playing && dots.landed }
    /// Play/Pause reaches both the surface and the screen's command; one press must act once.
    @State private var lastPlayPause = Date.distantPast
    private func playPause() {
        guard Date().timeIntervalSince(lastPlayPause) > 0.35 else { return }
        lastPlayPause = Date()
        log("remote: play/pause (state \(session.engine.state), phase \(session.phase))")
        if session.phase != .playing { session.wantsPause.toggle(); return }
        if dots.scrubPos != nil { confirmScrub(play: true) }
        else if session.engine.state == .playing { session.engine.pause() }
        else if session.engine.state == .paused { session.wantsPause = false; session.engine.play() }
        // still loading or seeking: the press is kept, not lost (a pause pressed then used to be swallowed)
        else { session.wantsPause.toggle() }
        poke()
    }
    private func confirmScrub(play: Bool) {
        dots.confirm()
        if play { dots.playAfterSeek = true }
    }
    private func cancelScrub() { dots.cancelScrub() }

    private func tapCycle() {
        // while scrubbing a tap does nothing: Play goes there, Back returns
        if dots.scrubPos != nil { poke(); return }
        if !controlsShown { dots.showsEndTime = false; poke(); return }
        if !dots.showsEndTime { dots.showsEndTime = true; dots.lastInput = Date(); return }
        dots.showsEndTime = false
        withAnimation(.smooth(duration: 0.3)) { controlsShown = false }
        dots.controlsOn = false
    }

    @ViewBuilder private func scrubPreview(_ now: Date) -> some View {
        let age = dots.scrubPos != nil ? 0 : now.timeIntervalSince(dots.lastScrub) + 1.1
        let pos = dots.scrubPos ?? dots.playhead
        if age < 1.4 {
            VStack(spacing: 10) {
                ScrubThumb(store: session.thumbs, seconds: pos, live: true, settled: dots.scrubPos == nil || now.timeIntervalSince(dots.lastScrub) > 0.3)
                    .frame(width: 320, height: 180).clipShape(RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.6), radius: 20, y: 10)
                Text((dots.runLevel > 0 ? String(repeating: dots.runDir > 0 ? "▸" : "◂", count: dots.runLevel) + "  " : "") + clock(pos))
                    .font(.system(size: 24, weight: .semibold).monospacedDigit()).foregroundStyle(.white)
            }
            .position(x: min(max(dots.x(of: pos), 280), 1640), y: scrubY - 150 - dots.lift)
            .opacity(age < 1.1 ? 1 : (1.4 - age) / 0.3)
        }
    }

    private var scrubLabels: some View {
        HStack {
            // where you are; the preview above the head already shows where you are going. Paused for real: the pause
            // mark beside it, so a pause never reads as a stall (Adam, 2026-12-13)
            HStack(spacing: 12) {
                if dots.paused && !session.waiting {
                    Image(systemName: "pause.fill").font(.system(size: 24, weight: .bold)).transition(.opacity)
                }
                Text(clock(dots.shownHead))
            }
            Spacer()
            // the second tap swaps time left for the clock time it will end
            Text(dots.showsEndTime && dots.scrubPos == nil
                 ? Date().addingTimeInterval(dots.duration - dots.playhead).formatted(date: .omitted, time: .shortened)
                 : "-" + clock(dots.duration - dots.shownHead))
        }
        .font(.system(size: 30, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white.opacity(0.95))
        .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
        .frame(width: 1680)
        .offset(x: 120, y: scrubY + 26 - liftAmount)
        .opacity(leaving ? 0 : dots.uiAlpha)
        .animation(.easeOut(duration: 0.12), value: leaving)
    }

    private var titleBlock: some View {
        let r = session.request
        return VStack(alignment: .leading, spacing: 6) {
            if r.item.isShow {
                Text("\(r.item.title) · S\(r.season ?? 1) · E\(r.episode ?? 1)").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                Text(session.episode?.name ?? "").font(.system(size: 46, weight: .bold)).foregroundStyle(.white)
            } else {
                Text(r.item.title).font(.system(size: 46, weight: .bold)).foregroundStyle(.white)
            }
        }
        .padding(.leading, 120).padding(.bottom, 230 + liftAmount)
        .frame(width: PW, height: PH, alignment: .bottomLeading)
        .opacity(controlsShown ? 1 : 0)
    }

    // MARK: the keys: native glass circles as native Menus (v1.5 item 5)

    private var controls: some View {
        HStack(spacing: 14) {
            if !session.request.item.isShow, session.collection.count > 1 {
                Menu {
                    Section("Collection") {
                        ForEach(session.collection, id: \.id) { m in
                            Button { session.play(movie: m) } label: {
                                if m.id == session.request.item.id { Label(m.title, systemImage: "checkmark") } else { Text(m.title) }
                            }
                        }
                    }
                } label: { keyIcon("square.stack") }
                    .nativeGlassKey().focused($keyFocus, equals: 0)
            }
            if session.request.item.isShow {
                // our own Episodes tab in the panel (the system menu would not open with a show's worth of episodes)
                Button { openSheet(at: tabs.firstIndex(of: "Episodes")) } label: { keyIcon("list.bullet.rectangle") }
                    .nativeGlassKey().focused($keyFocus, equals: 0)
            }
            Menu {
                Picker("Subtitles", selection: subBinding) {
                    Text("Off").tag(-1)
                    ForEach(session.subs.filter { !$0.isForced }) { t in Text(PlayerTracks.sub(t).title + "  ·  " + PlayerTracks.sub(t).sub).tag(t.id) }
                    if let s = session.sidecar { Text("English  ·  OpenSubtitles  ·  " + String(s.prefix(30))).tag(-2) }
                }
                .pickerStyle(.inline)
                if let offers = session.subOffers, !offers.isEmpty {
                    Section("OpenSubtitles") {
                        ForEach(offers) { o in
                            let name = String(o.release.prefix(44)) + (o.hearingImpaired ? "  ·  SDH" : "") + (o.byHash ? "  ·  Exact" : "")
                            Button { Task { await session.pick(o) } } label: {
                                if session.subPicked == o.id { Label(name, systemImage: "checkmark") }
                                else if session.subFetching == o.id { Label(name, systemImage: "arrow.down.circle") }
                                else { Text(name) }
                            }
                        }
                    }
                }
            } label: { keyIcon("captions.bubble") }
                .nativeGlassKey().focused($keyFocus, equals: 1)
            Menu {
                // plain buttons in a section (an inline Picker alone showed an empty menu on tvOS)
                Section("Audio") {
                    ForEach(session.audio) { t in
                        let name = PlayerTracks.audio(t).title + "  ·  " + PlayerTracks.audio(t).sub
                        Button { session.engine.selectAudioTrack(index: t.id) } label: {
                            if t.id == session.activeAudio { Label(name, systemImage: "checkmark") } else { Text(name) }
                        }
                    }
                }
                Button { RoutePicker.show() } label: { Label("Speaker", systemImage: "airplay.audio") }
            } label: { keyIcon("waveform") }
                .nativeGlassKey().focused($keyFocus, equals: 2)
            if session.pipPossible {
                Button { PiPKeeper.shared.start(session) } label: { keyIcon("pip.enter") }
                    .nativeGlassKey().focused($keyFocus, equals: 3)
            }
        }
        .padding(.trailing, 120).padding(.bottom, 200 + liftAmount)
        .frame(width: PW, height: PH, alignment: .bottomTrailing)
        .opacity(controlsShown ? 1 : 0)
        .disabled(!controlsShown)
    }

    private var subBinding: Binding<Int> {
        Binding(get: { session.sidecar != nil && session.activeSub == nil ? -2 : session.activeSub ?? -1 },
                set: { v in if v == -1 { session.engine.clearSubtitle() } else if v >= 0 { session.engine.selectSubtitleTrack(index: v) } })
    }
    private var audioBinding: Binding<Int> {
        Binding(get: { session.activeAudio ?? -1 }, set: { session.engine.selectAudioTrack(index: $0) })
    }

    @ViewBuilder private func episodeButtons(_ sn: PlaySession.Season) -> some View {
        ForEach(sn.episodes) { e in
            let on = sn.number == session.request.season && e.episodeNumber == session.request.episode
            Button { session.play(episode: e.episodeNumber, season: sn.number) } label: {
                if on { Label("\(e.episodeNumber). \(e.name)", systemImage: "checkmark") } else { Text("\(e.episodeNumber). \(e.name)") }
            }
        }
    }

    private func keyIcon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 26, weight: .semibold)).frame(width: 44, height: 44)
    }

    // MARK: the C2 sheet (v1.5 item 6)

    private var tabs: [String] { ["Info"] + (session.request.item.isShow ? ["Episodes"] : []) + (session.chapters.isEmpty ? [] : ["Chapters"]) + ["Audio", "Subtitles", "Video"] }
    private func tabKind(_ i: Int) -> String { tabs[min(i, tabs.count - 1)] }

    private func openSheet(at t: Int? = nil) {
        if let t { tab = t }
        poke()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { sheetOpen = true }
        dots.sheetOpen = true; dots.chaptersTab = tabKind(tab) == "Chapters"; dots.liftTarget = liftFor(tab)
        // from the episodes key: straight onto the episode playing
        let onEpisode = t != nil && tabKind(tab) == "Episodes" ? session.request.episode : nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60)); sheetFocus = .tab(tab)
            if let e = onEpisode { try? await Task.sleep(for: .milliseconds(250)); sheetFocus = .episode(e) }
        }
    }
    private func closeSheet() {
        dots.sheetOpen = false; dots.focusChapter = nil; dots.chaptersTab = false
        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { sheetOpen = false }
        dots.lastInput = Date()
    }
    private func liftFor(_ t: Int) -> Double { ["Info": 330, "Episodes": 400, "Chapters": 300, "Audio": 390, "Subtitles": 390, "Video": 360][tabKind(t)] ?? 330 }
    private var liftAmount: Double { sheetOpen ? liftFor(tab) : 0 }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 6) {
                ForEach(tabs.indices, id: \.self) { i in
                    Button { tab = i } label: { Text(tabs[i]) }
                        .buttonStyle(TabPill(active: tab == i))
                        .focused($sheetFocus, equals: .tab(i))
                }
            }
            .focusSection()
            .onMoveCommand { if $0 == .up { closeSheet() } }
            ZStack(alignment: .topLeading) {
                Group {
                    switch tabKind(tab) {
                    case "Info": infoPane
                    case "Chapters": chapterPane
                    case "Episodes": episodesPane
                    case "Audio": tracksPane(session.audio.map(PlayerTracks.audio), ids: session.audio.map(\.id), active: session.activeAudio,
                                             pick: { session.engine.selectAudioTrack(index: $0) }, options: audioOptions)
                    case "Subtitles": subsPane
                    default: videoPane
                    }
                }
                .id(tab)
                .transition(PaneSlide.transition(tabDir))
            }
            .frame(width: 1680, height: liftFor(tab) - 90, alignment: .topLeading)
            // the same sheet every time: a pane slides in from its edge and out of the other, clipped at the glass's
            // inner edge so it never leaves the sheet (Adam, 2026-12-14); room above and below for the focus lift
            .mask(Rectangle().padding(.horizontal, -36).padding(.vertical, -60))
        }
        // one glass surface under the tabs and their pane (Adam, 2026-12-13: it read as loose parts); it grows and
        // shrinks with each tab's height on the same spring
        .padding(.horizontal, 36).padding(.top, 26).padding(.bottom, 30)
        .modifier(PanelGlass())
        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: tab)
        .padding(.leading, 84).padding(.bottom, 30)
        .frame(width: PW, height: PH, alignment: .bottomLeading)
        .background(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(0.6), .black.opacity(0.9)], startPoint: .top, endPoint: .bottom).frame(height: 760)
        }
        .onChange(of: sheetFocus) { old, f in
            // up from the content always lands on the open tab
            if case .tab(let i) = f, i != tab, let old, !Self.isTab(old) { sheetFocus = .tab(tab); return }
            if case .tab = f, editing != nil { editing = nil }
            if case .tab(let i) = f, i != tab {
                tabDir = i > tab ? 1 : -1
                withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) { tab = i }
                dots.liftTarget = liftFor(i)
            }
            dots.chaptersTab = tabKind(tab) == "Chapters"
            if case .chapter(let c) = f { dots.focusChapter = c } else { dots.focusChapter = nil }
            dots.lastInput = Date()
        }
        .onExitCommand { closeSheet() }
    }

    static func isTab(_ f: SheetFocus) -> Bool { if case .tab = f { return true }; return false }

    private var infoPane: some View {
        let r = session.request, ep = session.episode
        return HStack(alignment: .top, spacing: 30) {
            Art(url: tmdbURL(ep?.stillPath ?? r.item.backdropPath, "w780")).frame(width: 360, height: 203).clipShape(RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(ep?.name ?? r.item.title).font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                    if r.item.isShow { Text("Season \(r.season ?? 1) · Episode \(r.episode ?? 1)").font(.system(size: 22, weight: .semibold)).foregroundStyle(titleTint) }
                }
                Text(ep?.overview ?? r.item.underlyingMedia.overview).font(.system(size: 23)).foregroundStyle(.white.opacity(0.78)).lineLimit(3).frame(width: 1200, alignment: .leading)
                FactRow(facts: Array(session.facts.prefix(6)))
            }
            .focusable().focused($sheetFocus, equals: .item(0))
        }
    }

    private var episodesPane: some View {
        EpisodesPane(session: session, focus: $sheetFocus, tint: titleTint, close: { closeSheet() })
    }

    private var chapterPane: some View {
        ScrollView(.horizontal) { LazyHStack(spacing: 24) {
            ForEach(Array(session.chapters.enumerated()), id: \.offset) { i, c in
                Button { dots.scrubPos = c.startSeconds; dots.confirm(); closeSheet() } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        ScrubThumb(store: session.thumbs, seconds: PlaySession.stillTime(c)).frame(width: 250, height: 141).clipShape(RoundedRectangle(cornerRadius: 12))
                        let generic = c.name.isEmpty || c.name.range(of: #"^(Chapter|Kapitel|Chapitre)?\s*\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil
                        VStack(alignment: .leading, spacing: 4) {
                            Text(clock(c.startSeconds)).foregroundStyle(titleTint).monospacedDigit()
                            Text(generic ? "\(i + 1)" : c.name).foregroundStyle(.white.opacity(generic ? 0.5 : 0.85)).lineLimit(1)
                        }.font(.system(size: 21, weight: .semibold))
                    }
                    .frame(width: 250, alignment: .leading)
                }
                .buttonStyle(ChapterPress())
                .focused($sheetFocus, equals: .chapter(i))
            }
        }
        .padding(.vertical, 12) }
        .scrollClipDisabled()
        .frame(width: 1680, alignment: .leading)
        .focusSection()
    }

    private func tracksPane(_ tracks: [Track], ids: [Int], active: Int?, pick: @escaping (Int) -> Void, options: [Option]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("TRACKS").font(.system(size: 16, weight: .bold)).kerning(1.6).foregroundStyle(.white.opacity(0.45))
            // many tracks: the row scrolls with focus, and the rest wait off the edge
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(tracks.indices, id: \.self) { i in
                        Button { if !tracks[i].skipped, i < ids.count { pick(ids[i]) } } label: { TrackLabel(track: tracks[i]) }
                            .buttonStyle(CardPill(on: i < ids.count && ids[i] == active, dim: tracks[i].skipped))
                            .focused($sheetFocus, equals: .item(i))
                    }
                }
                .padding(.vertical, 8)
            }
            .scrollClipDisabled()
            .frame(width: 1680, alignment: .leading)
            .focusSection()
            Text(editing == nil ? "OPTIONS" : editing == .subs ? "TIMING" : "DELAY").font(.system(size: 16, weight: .bold)).kerning(1.6).foregroundStyle(.white.opacity(0.45)).padding(.top, 6)
            ZStack(alignment: .leading) {
                if let e = editing { timingEditor(e).transition(.move(edge: .bottom).combined(with: .opacity)) }
                else {
                    HStack(spacing: 10) {
                        ForEach(options.indices, id: \.self) { i in
                            Button { options[i].next() } label: { OptionLabel(name: options[i].name, value: options[i].value) }
                                .buttonStyle(CardPill(on: options[i].lit, dim: false))
                                .focused($sheetFocus, equals: .opt(i))
                        }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .focusSection()
            detailLine(tracks: tracks, ids: ids, active: active)
        }
    }

    private var subsPane: some View {
        var tracks = session.subs.map(PlayerTracks.sub), ids = session.subs.map(\.id)
        tracks.insert(Track(title: "Off", sub: "None", detail: ""), at: 0); ids.insert(-1, at: 0)
        if let s = session.sidecar { tracks.append(Track(title: "English", sub: "SRT · OpenSubtitles", detail: s)); ids.append(-2) }
        tracks.append(Track(title: "Get more", sub: "OpenSubtitles", detail: "")); ids.append(-3)
        let active = session.activeSub ?? (session.sidecar != nil ? -2 : -1)
        return tracksPane(tracks, ids: ids, active: active, pick: { id in
            switch id {
            case -1: session.engine.clearSubtitle()
            case -2: break
            case -3: Task { await session.getMoreSubtitles() }
            default: session.engine.selectSubtitleTrack(index: id)
            }
        }, options: subOptions)
    }

    private func detailLine(tracks: [Track], ids: [Int], active: Int?) -> some View {
        var text = ids.firstIndex(where: { $0 == active }).map { tracks[$0].detail } ?? ""
        if case .item(let i) = sheetFocus, i < tracks.count { text = tracks[i].detail }
        return Text(text).font(.system(size: 21, weight: .medium)).foregroundStyle(.white.opacity(0.62))
            .contentTransition(.opacity).animation(.smooth(duration: 0.2), value: text)
    }

    private var audioOptions: [Option] { [
        Option(name: "Speaker", value: AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "TV", next: { RoutePicker.show() }),
        Option(name: "Delay", value: Self.ms(picks.audioMs), lit: picks.audioMs != 0, next: { editTiming(.audio) }),
    ] }
    private var subOptions: [Option] { [
        Option(name: "Timing", value: (picks.subSynced ? "Auto  " : "") + Self.secs(picks.subMs), lit: picks.subMs != 0 || picks.subSynced, next: { editTiming(.subs) }),
        Option(name: "Size", value: ["Medium", "Large", "Small"][picks.subSize], next: { picks.subSize = (picks.subSize + 1) % 3 }),
        Option(name: "Colour", value: ["White", "Yellow", "Lamp"][picks.subColour], next: { picks.subColour = (picks.subColour + 1) % 3 }),
        Option(name: "Weight", value: ["Semibold", "Regular", "Bold"][picks.subWeight], next: { picks.subWeight = (picks.subWeight + 1) % 3 }),
        Option(name: "Edge", value: ["Shadow", "Outline", "None"][picks.subEdge], next: { picks.subEdge = (picks.subEdge + 1) % 3 }),
        Option(name: "Background", value: ["Off", "Dim", "Solid"][picks.subBack], lit: picks.subBack > 0, next: { picks.subBack = (picks.subBack + 1) % 3 }),
        Option(name: "Position", value: ["Bottom", "Raised", "Top"][picks.subPos], next: { picks.subPos = (picks.subPos + 1) % 3 }),
    ] }

    @State private var choosingQuality = false
    private func editQuality() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { choosingQuality = true }
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(80)); sheetFocus = .opt(0) }
    }

    enum Timing { case subs, audio }
    private func editTiming(_ t: Timing) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { editing = t }
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(80)); sheetFocus = .opt(t == .subs ? 2 : 1) }
    }
    static func secs(_ ms: Int) -> String { ms == 0 ? "0.0 s" : String(format: "%+.1f s", Double(ms) / 1000) }
    static func ms(_ ms: Int) -> String { ms == 0 ? "0 ms" : String(format: "%+d ms", ms) }

    private func timingEditor(_ t: Timing) -> some View {
        let steps = t == .subs ? [-500, -100, 100, 500] : [-50, -10, 10, 50]
        let value = t == .subs ? Self.secs(picks.subMs) : Self.ms(picks.audioMs)
        func nudge(_ d: Int) {
            if t == .subs { picks.subMs += d; picks.subSynced = false }
            else { picks.audioMs += d; session.engine.setAudioDelay(Double(picks.audioMs) / 1000) }
        }
        return HStack(spacing: 10) {
            ForEach(0..<2, id: \.self) { i in
                Button { nudge(steps[i]) } label: { OptionLabel(name: "", value: t == .subs ? String(format: "%.1f", Double(steps[i]) / 1000) : "\(steps[i])") }
                    .buttonStyle(CardPill(on: false, dim: false)).focused($sheetFocus, equals: .opt(i))
            }
            Text(syncing ? "· · ·" : value).font(.system(size: 30, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                .frame(width: 170).contentTransition(.numericText()).animation(.snappy, value: value)
            ForEach(2..<4, id: \.self) { i in
                Button { nudge(steps[i]) } label: { OptionLabel(name: "", value: t == .subs ? String(format: "+%.1f", Double(steps[i]) / 1000) : "+\(steps[i])") }
                    .buttonStyle(CardPill(on: false, dim: false)).focused($sheetFocus, equals: .opt(i))
            }
            if t == .subs {
                Button {
                    syncing = true
                    Task { @MainActor in
                        if let o = await session.autoTime() { picks.subMs = Int(o * 1000); picks.subSynced = true }
                        syncing = false
                    }
                } label: { OptionLabel(name: "", value: "Auto") }
                    .buttonStyle(CardPill(on: picks.subSynced, dim: false)).focused($sheetFocus, equals: .opt(4))
            }
            Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { editing = nil } } label: { OptionLabel(name: "", value: "Done") }
                .buttonStyle(CardPill(on: false, dim: false)).focused($sheetFocus, equals: .opt(5))
        }
    }

    private var videoPane: some View {
        var opts = [
            Option(name: "Speed", value: ["Normal", "1.25×", "1.5×", "0.75×"][picks.speed], lit: picks.speed > 0, next: {
                picks.speed = (picks.speed + 1) % 4; session.engine.setRate([1, 1.25, 1.5, 0.75][picks.speed])
            }),
            Option(name: "Ambient", value: ["Balanced", "Vivid", "Subtle", "Off"][picks.ambientMode], lit: picks.ambientMode != 3, next: {
                withAnimation(.smooth(duration: 0.5)) { picks.ambientMode = (picks.ambientMode + 1) % 4 }
            }),
        ]
        if session.qualities.count > 1 {
            opts.insert(Option(name: "Quality", value: session.liveQuality, next: { editQuality() }), at: 0)
        }
        return VStack(alignment: .leading, spacing: 16) {
            Text(choosingQuality ? "QUALITY" : "PICTURE").font(.system(size: 16, weight: .bold)).kerning(1.6).foregroundStyle(.white.opacity(0.45))
            ZStack(alignment: .leading) {
                if choosingQuality {
                    HStack(spacing: 10) {
                        ForEach(Array(session.qualities.enumerated()), id: \.element.magnet) { i, c in
                            Button {
                                // the panel goes and the bar becomes the loading ring (focus no longer falls back to Info)
                                guard c.magnet != session.currentMagnet else { withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { choosingQuality = false }; return }
                                choosingQuality = false
                                closeSheet()
                                Task { await session.switchTo(c) }
                            } label: {
                                HStack(spacing: 10) {
                                    if c.magnet == session.recommended { Circle().fill(session.dots.accent).frame(width: 9, height: 9) }
                                    OptionLabel(name: PlaySession.label(c), value: c.size ?? "")
                                }
                                .padding(.leading, c.magnet == session.recommended ? 14 : 0)
                            }
                                .buttonStyle(CardPill(on: c.magnet == session.currentMagnet, dim: false))
                                .focused($sheetFocus, equals: .opt(i))
                        }
                        Button {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { choosingQuality = false }
                            // back on the Quality row, still in Video (its key vanishing dropped focus to the Info tab)
                            Task { @MainActor in try? await Task.sleep(for: .milliseconds(60)); sheetFocus = .opt(0) }
                        } label: { OptionLabel(name: "", value: "Done") }
                            .buttonStyle(CardPill(on: false, dim: false)).focused($sheetFocus, equals: .opt(9))
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    HStack(spacing: 10) {
                        ForEach(opts.indices, id: \.self) { i in
                            Button { opts[i].next() } label: { OptionLabel(name: opts[i].name, value: opts[i].value) }
                                .buttonStyle(CardPill(on: opts[i].lit, dim: false))
                                .focused($sheetFocus, equals: .opt(i))
                        }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .focusSection()
            Text("STREAM").font(.system(size: 16, weight: .bold)).kerning(1.6).foregroundStyle(.white.opacity(0.45)).padding(.top, 6)
            FactRow(facts: session.facts)
        }
    }

    // MARK: timing

    /// A press only stamps the time. State changes only when the controls appear or hide.
    private func poke() {
        dots.lastInput = Date()
        dots.controlsOn = true
        if !controlsShown { withAnimation(.smooth(duration: dots.landed ? 0.3 : 0.6)) { controlsShown = true } }
    }
    private func watchHide() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            if controlsShown, !sheetOpen, keyFocus == nil, barHasFocus, dots.scrubPos == nil, session.engine.state == .playing,
               Date().timeIntervalSince(dots.lastInput) > 3.5 {
                withAnimation(.smooth(duration: 0.3)) { controlsShown = false }
                dots.controlsOn = false; dots.showsEndTime = false
            }
        }
    }
    /// A confirmed scrub seeks the engine (the dots have already glided there).
    private func watchSeek() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
            if let p = dots.pendingSeek {
                dots.pendingSeek = nil
                session.seekingTo = p
                let t0 = Date()
                await session.engine.seek(to: p)
                log("seek to \(Int(p)) s took \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
                session.seekingTo = nil
                if dots.playAfterSeek { dots.playAfterSeek = false; session.engine.play() }
            }
        }
    }

    /// Back with the bar hidden: the dots burst up and out, then the page returns.
    private func leave() {
        if sheetOpen { closeSheet(); return }
        // Back while scrubbing goes back to where you were, not out
        if dots.scrubPos != nil { cancelScrub(); poke(); return }
        guard !leaving else { return }
        leaving = true
        router.pageAway = false
        session.stop()
        var t = Transaction(); t.disablesAnimations = true
        // the dots (the sphere, or the scrubber) go back into the page's field, each to its own place, as the
        // picture fades and the page returns under them
        dots.controlsOn = true
        dots.goHome()
        router.playStage?.handOff(false)
        withAnimation(.smooth(duration: 0.35)) { picOn = false; controlsShown = false }
        withAnimation(.smooth(duration: 0.7).delay(0.15)) { backdrop = 0 }
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(850)); withTransaction(t) { close() } }
    }

    private func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct Picks {
    var subMs = 0, subSynced = false, audioMs = 0
    var subSize = 0, subColour = 0, subWeight = 0, subEdge = 0, subBack = 0, subPos = 0
    var speed = 0, ambientMode = 0
    var ambient: Bool { ambientMode != 3 }
    var ambientLevel: Double { [0.62, 0.85, 0.4, 0][ambientMode] }
}

enum SheetFocus: Hashable { case tab(Int), item(Int), opt(Int), chapter(Int), season(Int), episode(Int) }

/// Pictures of moments, as Infuse does it: a second reader on the same link (the engine's FrameExtractor, which
/// steps aside whenever playback is short of data) can picture any moment, loaded or not. The chapter stills come
/// first, then one every minute across the file, so a scrub anywhere has a near picture at once while its own is
/// made. Pictures are kept, one per 10 s.
@MainActor
final class ThumbStore: ObservableObject {
    /// Bumped on every new picture, so a preview or chapter on screen redraws the moment its picture arrives
    /// (it said "loading" over a picture it already had: nothing told the view).
    @Published private(set) var version = 0
    private let engine: AetherEngine
    private var extractor: FrameExtractor?
    private var images: [Int: CGImage] = [:]
    private var urgent: [Int] = [], background: [Int] = []
    private var pending = Set<Int>()
    private var failed: [Int: Date] = [:]
    private var worker: Task<Void, Never>?
    /// A second reader just for what you are scrubbing to, so it never waits behind the background fill.
    private var scrubber: FrameExtractor?
    private var scrubWorker: Task<Void, Never>?
    /// The stream link, for the second reader.
    var streamURL: URL?
    /// Pictures kept on disk per title and episode, so a second open has its chapters and previews at once.
    private var dir: URL
    init(engine: AetherEngine, key: String) {
        self.engine = engine
        dir = URL(fileURLWithPath: "/")
        open(key)
    }
    /// Points the store at a title's own folder (a new episode in the same player gets its own pictures).
    func open(_ key: String) {
        let safe = key.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        onDisk = []; order = []; images = [:]; reading = []
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("thumbs/" + safe, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // only the list of what is on disk, off the main thread; each picture is read when it is shown. Reading
        // all of them here (656 for one film) froze the remote for seconds on a second play, and held 100+ MB.
        let d = dir
        Task.detached(priority: .userInitiated) { [weak self] in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []
            let have = Set(names.compactMap { Int(($0 as NSString).deletingPathExtension) })
            await MainActor.run { self?.onDisk.formUnion(have); self?.version &+= 1; log("thumbs: \(have.count) on disk for \(safe)") }
        }
    }
    private var onDisk = Set<Int>()
    private var order: [Int] = []
    /// A picture in memory, or read from disk now (a small JPEG); at most 90 kept decoded.
    /// In memory, or nil. A picture on disk is read and decoded off the main thread and arrives with a version
    /// bump: reading it here, in a view's body, stalled frames (every new picture redrew every thumb, and each one
    /// searched and decoded its neighbours from disk).
    private func picture(_ b: Int) -> CGImage? {
        if let i = images[b] { return i }
        if onDisk.contains(b) { readDisk(b) }
        return nil
    }
    private var reading: Set<Int> = []
    private func readDisk(_ b: Int) {
        guard !reading.contains(b) else { return }
        reading.insert(b)
        let url = dir.appendingPathComponent("\(b).jpg")
        Task.detached(priority: .userInitiated) { [weak self] in
            let opts = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            let cg = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, opts) }
            await MainActor.run {
                guard let self else { return }
                self.reading.remove(b)
                if let cg { self.hold(b, cg); self.bump() } else { self.onDisk.remove(b) }
            }
        }
    }
    /// One redraw per frame at most, however many pictures land in it.
    private var bumping = false
    private func bump() {
        guard !bumping else { return }
        bumping = true
        Task { @MainActor in self.bumping = false; self.version &+= 1 }
    }
    private func hold(_ b: Int, _ cg: CGImage) {
        if images[b] == nil { order.append(b) }
        images[b] = cg
        if order.count > 240 { let old = order.removeFirst(); if old != b { images[old] = nil } }
    }
    /// The nearest picture to a moment, for Ambient.
    func near(_ s: Double) -> CGImage? { let b = bucket(s); return picture(b) ?? nearest(b, within: 6) }
    private func keep(_ b: Int, _ cg: CGImage) {
        hold(b, cg); onDisk.insert(b)
        bump()
        let url = dir.appendingPathComponent("\(b).jpg")
        Task.detached(priority: .utility) {
            guard let d = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(d, cg, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
            CGImageDestinationFinalize(d)
        }
    }

    private func bucket(_ s: Double) -> Int { max(0, Int(s / 10)) }

    enum Look { case picture(CGImage), near(CGImage), coming(CGImage?), timeOnly }
    /// Its own picture; or the nearest kept picture (dimmed) while its own is made; or the time alone.
    /// `ask`: fetch it if missing. While a scrub is still moving nothing is asked and nothing spins: its own picture
    /// bright if kept, else the nearest one dimmed; once it rests, the ask and (if still missing) the ring.
    func look(_ seconds: Double, ask: Bool = true) -> Look {
        let b = bucket(seconds)
        if let i = picture(b) { return .picture(i) }
        if ask { want(b, urgent: true) }
        guard ask, pending.contains(b) else { return nearest(b, within: 30).map { .near($0) } ?? .timeOnly }
        return .coming(nearest(b, within: 30))
    }
    func image(at seconds: Double) -> CGImage? { if case .picture(let i) = look(seconds) { return i }; return nil }
    /// Memory only; the closest picture on disk is sent for, so it is there on the next look.
    private func nearest(_ b: Int, within: Int) -> CGImage? {
        for d in 1...within { if let i = images[b - d] ?? images[b + d] { return i } }
        for d in 1...within {
            if onDisk.contains(b - d) { readDisk(b - d); break }
            if onDisk.contains(b + d) { readDisk(b + d); break }
        }
        return nil
    }

    /// After the first frame: the chapters at once, then a picture a minute across the whole file.
    func prime(duration: Double, chapters: [Double], around: Double) {
        first(chapters)
        log("thumbs: prime, length \(Int(duration)) s, \(chapters.count) chapters")
        guard duration > 0 else { return }
        let n = bucket(duration)
        for b in stride(from: bucket(around), through: n, by: 6) { want(b, urgent: false) }
        for b in stride(from: 0, to: bucket(around), by: 6) { want(b, urgent: false) }
    }
    /// A self-test once per play: one picture from a fresh reader, every step logged, so the TV's own log says
    /// where previews stop (the same link gives a picture in 2.4 s from the Mac with ffmpeg).
    func selfTest() {
        guard let url = streamURL else { log("selftest: no stream link"); return }
        Task.detached(priority: .utility) {
            let t0 = Date()
            log("selftest: opening a reader on \(url.host() ?? "?")")
            let x = FrameExtractor(url: url)
            for at in [60.0, 600.0] {
                let t1 = Date()
                log("selftest: asking for \(Int(at)) s")
                let o = await x.thumbnailOutcome(at: at, maxWidth: 320)
                let how: String = { switch o { case .image(let i): "picture \(i.width)x\(i.height)"; case .yielded: "yielded"; case .unavailable: "unavailable" } }()
                log("selftest: \(Int(at)) s -> \(how) in \(String(format: "%.2f", Date().timeIntervalSince(t1))) s (total \(String(format: "%.1f", Date().timeIntervalSince(t0))) s)")
            }
            await x.shutdown()
        }
    }
    func first(_ moments: [Double]) { for m in moments.reversed() { want(bucket(m), urgent: true) } }
    func reset() {
        let old = extractor, old2 = scrubber; Task { await old?.shutdown(); await old2?.shutdown() }
        extractor = nil; scrubber = nil; images = [:]; urgent = []; background = []; pending = []; failed = [:]
    }

    private func want(_ b: Int, urgent u: Bool) {
        guard images[b] == nil, !onDisk.contains(b) else { return }
        if let f = failed[b], Date().timeIntervalSince(f) < 30 { return }
        if pending.contains(b) {
            // promoted from the slow fill: the urgent reader has to be started for it, or it waits forever (the ring
            // that never went away on Dune's chapters, 2026-12-14)
            if u, let i = background.firstIndex(of: b) { background.remove(at: i); urgent.insert(b, at: 0); runUrgent() }
            else if u, let i = urgent.firstIndex(of: b), i > 0 { urgent.remove(at: i); urgent.insert(b, at: 0) }
            return
        }
        pending.insert(b)
        if u { urgent.insert(b, at: 0); runUrgent() } else { background.append(b); run() }
    }

    /// The scrub reader: the newest ask first; older asks it has not reached go back to the fill.
    private func runUrgent() {
        guard scrubWorker == nil else { return }
        scrubWorker = Task { [weak self] in
            // wait for the scrub to rest a moment: a fast swipe asks for many moments, only the last one matters
            try? await Task.sleep(for: .milliseconds(140))
            while let self, !Task.isCancelled, !self.urgent.isEmpty {
                let b = self.urgent.removeFirst()
                // the moments around it next (a small region), ahead of the slow fill
                for n in [b + 1, b - 1, b + 2, b - 2] where n >= 0 && self.images[n] == nil && !self.onDisk.contains(n) && !self.pending.contains(n) {
                    self.pending.insert(n); self.background.insert(n, at: 0)
                }
                if self.urgent.count > 3 { self.background.insert(contentsOf: self.urgent.suffix(from: 3), at: 0); self.urgent = Array(self.urgent.prefix(3)) }
                if self.scrubber == nil, let url = self.streamURL { self.scrubber = FrameExtractor(url: url) }
                log("thumb urgent \(b * 10) s: asking")
                let t0 = Date(), reader = self.scrubber
                // one reader for the life of the file, never killed: the first read opens the file over the network
                // and can take many seconds on the TV; killing it on a timeout meant it never finished opening
                let o = await reader?.thumbnailOutcome(at: Double(b) * 10 + 1, maxWidth: 320)
                let how: String = { switch o { case .image: "ok"; case .yielded: "yielded"; case .unavailable: "unavailable"; case nil: "no reader" } }()
                log("thumb urgent \(b * 10) s: \(how) in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s")
                if let cg = o?.image { self.keep(b, cg) } else { self.failed[b] = Date() }
                self.pending.remove(b)
                if !self.background.isEmpty { self.run() }
            }
            self?.scrubWorker = nil
        }
    }

    /// A picture, or nil if it takes longer than `seconds` (a stuck read never holds the queue).
    /// Not a task group: a group waits for every child before it returns, so a read that ignores cancellation
    /// held the whole queue (previews "loading forever"). The first answer wins; the loser is left to finish alone.
    nonisolated static func within(_ seconds: Double, _ work: @escaping @Sendable () async -> CGImage?) async -> CGImage? {
        final class Once: @unchecked Sendable {
            private let lock = NSLock(); private var c: CheckedContinuation<CGImage?, Never>?
            init(_ c: CheckedContinuation<CGImage?, Never>) { self.c = c }
            func resume(_ v: CGImage?) { lock.lock(); let k = c; c = nil; lock.unlock(); k?.resume(returning: v) }
        }
        return await withCheckedContinuation { (k: CheckedContinuation<CGImage?, Never>) in
            let once = Once(k)
            Task.detached { once.resume(await work()) }
            Task.detached { try? await Task.sleep(for: .seconds(seconds)); once.resume(nil) }
        }
    }

    /// Playback first: while it starts, seeks or buffers, the fill waits (each picture is another connection to the
    /// same file, and Real-Debrid measured 21 to 189 Mb/s on one link, 2026-12-13).
    var hold = false
    var busy: () -> Bool = { false }
    #if DEBUG
    static let noFill = ProcessInfo.processInfo.arguments.contains("-noFill")
    #else
    static let noFill = false
    #endif
    private func run() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, !Task.isCancelled {
                guard !self.background.isEmpty else { break }
                while self.hold || self.busy() || Self.noFill { try? await Task.sleep(for: .milliseconds(500)); if Task.isCancelled { return } }
                let b = self.background.removeFirst()
                guard self.images[b] == nil, !self.onDisk.contains(b) else { self.pending.remove(b); continue }
                let at = Double(b) * 10 + 1
                let engine = self.engine
                var cg = await Self.within(3) { await engine.scrubThumbnail(atSeconds: at, maxWidth: 320) }
                if cg == nil {
                    // its own reader on the same link, not coupled to playback's yield (it would stand aside all along
                    // on a single debrid stream)
                    if self.extractor == nil, let url = self.streamURL { self.extractor = FrameExtractor(url: url) }
                    if let x = self.extractor { cg = await x.thumbnail(at: at, maxWidth: 320) }
                }
                log("thumb fill \(b * 10) s: \(cg == nil ? "none" : "ok")")
                if let cg { self.keep(b, cg) } else { self.failed[b] = Date() }
                self.pending.remove(b)
            }
            self?.worker = nil
        }
    }
}

/// A picture of a moment: its own, or the nearest dimmed with a small chase for the moment its own takes, or (not
/// loaded yet) nothing, and the time beside it says where you are going.
private struct ScrubThumb: View {
    @ObservedObject var store: ThumbStore
    let seconds: Double
    var live = false
    /// The scrub has rested: ask for its picture and, if it is coming, show the ring.
    var settled = true
    @State private var tick = 0
    var body: some View {
        let look = { _ = tick; _ = store.version; return store.look(seconds, ask: settled) }()
        ZStack {
            switch look {
            case .picture(let i): Image(decorative: i, scale: 1).resizable().scaledToFill()
            case .near(let i): Color(white: 0.08); Image(decorative: i, scale: 1).resizable().scaledToFill().opacity(0.45)
            case .coming(let i):
                Color(white: 0.08)
                // a picture to show: no ring (Adam, 2026-12-14); the ring only while there is nothing at all
                if let i { Image(decorative: i, scale: 1).resizable().scaledToFill().opacity(0.45) } else { WaitRing().scaleEffect(0.45) }
            // nothing to show for this moment: the time below says where you are going
            case .timeOnly: Color.clear
            }
        }
        .task(id: live ? -1 : Int(seconds / 10)) {
            guard !live else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400)); tick += 1
                if case .picture = store.look(seconds) { break }
            }
        }
    }
}

/// A chapter: lifts and brightens in focus, whether or not its still has arrived.
private struct ChapterPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .scaleEffect(focused ? 1.08 : 1, anchor: .bottom)
                .brightness(focused ? 0.06 : -0.1)
                .shadow(color: .black.opacity(focused ? 0.5 : 0), radius: 16, y: 10)
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: focused)
        }
    }
}

/// The subtitles: text cues in the chosen style, bitmap cues (PGS, VobSub) as their images.
private struct SubtitleText: View {
    @ObservedObject var engine: AetherEngine
    let offset: Double
    let size: Int, colour: Int, weight: Int, edge: Int, back: Int, position: Int
    let lift: Double
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let now = engine.clock.currentTime - offset
            let on = engine.subtitleCues.filter { $0.startTime <= now && now <= $0.endTime }
            VStack(spacing: 6) {
                if position == 2 { lines(on); Spacer() } else { Spacer(); lines(on) }
            }
            .padding(.bottom, position == 1 ? 180 + lift : 80 + lift)
            .padding(.top, 80)
            .frame(width: PW, height: PH)
            .animation(.smooth(duration: 0.3), value: lift)
        }
    }
    @ViewBuilder private func lines(_ on: [SubtitleCue]) -> some View {
        ForEach(on) { c in
            switch c.body {
            case .text(let t): styled(t)
            case .richText(let runs): styled(runs.map(\.text).joined())
            case .image(let img):
                Image(decorative: img.cgImage, scale: 1).resizable().scaledToFit()
                    .frame(width: img.position.width * PW, height: img.position.height * PH)
            @unknown default: EmptyView()
            }
        }
    }
    private func styled(_ t: String) -> some View {
        let fs: CGFloat = [44, 54, 36][size]
        let fw: Font.Weight = [.semibold, .regular, .bold][weight]
        let fg: Color = [.white, Color(red: 1, green: 0.92, blue: 0.35), Theme.lamp][colour]
        return Text(t).font(.system(size: fs, weight: fw)).multilineTextAlignment(.center).foregroundStyle(fg)
            .shadow(color: .black.opacity(edge == 0 ? 0.9 : 0), radius: 4, y: 2)
            .shadow(color: .black.opacity(edge == 1 ? 1 : 0), radius: 1)
            .shadow(color: .black.opacity(edge == 1 ? 1 : 0), radius: 1)
            .padding(.horizontal, back > 0 ? 18 : 0).padding(.vertical, back > 0 ? 6 : 0)
            .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity([0, 0.5, 0.85][back])))
            .frame(maxWidth: 1500)
    }
}


/// Player diagnostics, readable from the device console ("[dion]" lines).
func log(_ s: String) { fputs("[dion] " + s + "\n", stderr) }

/// The system's speaker and AirPlay picker, opened from a key (tvOS has no public call to present it, so the
/// picker's own button is pressed).
@MainActor
enum RoutePicker {
    private static var view: AVRoutePickerView?
    static func show() {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        let v = view ?? AVRoutePickerView(frame: CGRect(x: -100, y: -100, width: 44, height: 44))
        if v.superview == nil { window.addSubview(v) }
        view = v
        func find(_ x: UIView) -> UIButton? { (x as? UIButton) ?? x.subviews.lazy.compactMap(find).first }
        let b = find(v)
        log("route picker: button \(b == nil ? "missing" : "found")")
        b?.sendActions(for: .primaryActionTriggered)
    }
}


/// Logs every main-thread stall over 250 ms: while one lasts, the remote does nothing.
enum Stall {
    nonisolated(unsafe) private static var started = false
    static func watch() {
        guard !started else { return }; started = true
        Thread.detachNewThread {
            while true {
                let sent = Date(), done = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { done.signal() }
                if done.wait(timeout: .now() + 0.25) == .timedOut {
                    done.wait()
                    log("stall: main thread blocked \(Int(Date().timeIntervalSince(sent) * 1000)) ms")
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
    }
}


/// The Episodes tab: a row of seasons, then the chosen season's episodes as picture cards. Moving across the seasons
/// does nothing; clicking one slides the cards out and the new season's in from the side it lies on, once per click,
/// however far the jump (Adam, 2026-12-13). Its own view with its own season, so the cards always redraw.
private struct EpisodesPane: View {
    @ObservedObject var session: PlaySession
    var focus: FocusState<SheetFocus?>.Binding
    let tint: Color
    let close: () -> Void
    @State private var season: Int?
    @State private var dir = 1

    private var all: [PlaySession.Season] {
        session.seasons.isEmpty ? [PlaySession.Season(number: session.request.season ?? 1, episodes: session.episodes)] : session.seasons
    }
    private var shown: Int { season ?? session.request.season ?? 1 }

    var body: some View {
        let sn = all.first { $0.number == shown } ?? all.first
        VStack(alignment: .leading, spacing: 22) {
            ScrollView(.horizontal) { HStack(spacing: 10) {
                ForEach(all) { x in
                    Button {
                        guard x.number != shown else { return }
                        dir = x.number > shown ? 1 : -1
                        withAnimation(.spring(response: 0.46, dampingFraction: 0.9)) { season = x.number }
                    } label: { Text("Season \(x.number)") }
                    .buttonStyle(ChipPill(on: x.number == shown, dim: false))
                    .focused(focus, equals: .season(x.number))
                }
            } }
            .scrollClipDisabled()
            .focusSection()
            ZStack(alignment: .topLeading) {
                cards(sn)
                    .id(shown)
                    .transition(PaneSlide.transition(dir))
            }
            .frame(width: 1680, alignment: .topLeading)
            .mask(Rectangle().padding(.horizontal, -36).padding(.vertical, -60))
            .focusSection()
        }
    }

    private func cards(_ sn: PlaySession.Season?) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) { LazyHStack(spacing: 24) {
                ForEach(Array((sn?.episodes ?? []).enumerated()), id: \.element.id) { i, e in
                    let on = sn?.number == session.request.season && e.episodeNumber == session.request.episode
                    Button { close(); session.play(episode: e.episodeNumber, season: sn?.number) } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            Art(url: tmdbURL(e.stillPath, "w300")).frame(width: 250, height: 141).clipShape(RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text("E\(e.episodeNumber)").foregroundStyle(tint).monospacedDigit()
                                    if on { Image(systemName: "checkmark").foregroundStyle(tint) }
                                }
                                Text(e.name).foregroundStyle(.white.opacity(on ? 1 : 0.85)).lineLimit(1)
                            }.font(.system(size: 21, weight: .semibold))
                        }
                        .frame(width: 250, alignment: .leading)
                    }
                    .buttonStyle(ChapterPress())
                    .focused(focus, equals: .episode(e.episodeNumber))
                    .id(i)
                }
            }
            .padding(.vertical, 12) }
            .scrollClipDisabled()
            .onAppear { if let i = sn?.episodes.firstIndex(where: { $0.episodeNumber == session.request.episode }), sn?.number == session.request.season { proxy.scrollTo(i, anchor: .leading) } }
        }
    }
}


/// The player panel's surface: native Liquid Glass, darkened so the words read over any picture.
/// The glass sits behind the panes as its own layer: wrapped round them, every frame of a slide redrew the glass.
private struct PanelGlass: ViewModifier {
    #if DEBUG
    /// -sheetGlass glass|material|dark, to measure what the surface costs
    static let mode: String = { let a = ProcessInfo.processInfo.arguments; return a.firstIndex(of: "-sheetGlass").flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } ?? "glass" }()
    #else
    /// Adam, 2026-12-14: Liquid Glass, now at 57-59 fps with the page under the player hidden
    static let mode = "glass"
    #endif
    func body(content: Content) -> some View {
        if Self.mode == "dark" {
            content.background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 40, style: .continuous))
        } else if Self.mode == "material" {
            content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
        } else if #available(tvOS 26.0, *) {
            content.background { Color.clear.glassEffect(.regular.tint(.black.opacity(0.38)), in: .rect(cornerRadius: 40)) }
        } else {
            content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
        }
    }
}

/// A short slide with a fade: the new pane comes in from the edge it is on, the old one leaves by the other.
private enum PaneSlide {
    static func transition(_ dir: Int) -> AnyTransition {
        .asymmetric(insertion: .offset(x: dir > 0 ? 260 : -260).combined(with: .opacity),
                    removal: .offset(x: dir > 0 ? -260 : 260).combined(with: .opacity))
    }
}


#if DEBUG
/// Dropped-frame meter for -sheetCycle: per label, the frames, the slow ones (over 20 ms) and the worst.
@MainActor
final class Hitch: NSObject {
    static let shared = Hitch()
    // the stats printed belong to the stage that just ended, so they carry its name (they carried the next one's)
    var label = "" { didSet { if oldValue != label { flush(oldValue) } } }
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var frames = 0, slow = 0, worst = 0.0, sum = 0.0
    func start() {
        link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }
    @objc private func tick(_ l: CADisplayLink) {
        defer { last = l.timestamp }
        guard last > 0 else { return }
        let dt = (l.timestamp - last) * 1000
        frames += 1; sum += dt; worst = max(worst, dt); if dt > 20 { slow += 1 }
    }
    func flush(_ name: String? = nil) {
        guard frames > 0 else { return }
        log("hitch: \(name ?? label) frames \(frames) fps \(Int(Double(frames) * 1000 / max(1, sum))) slow \(slow) worst \(Int(worst))ms")
        frames = 0; slow = 0; worst = 0; sum = 0
    }
}
#endif
