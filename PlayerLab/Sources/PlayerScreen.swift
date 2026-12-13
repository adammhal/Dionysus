import SwiftUI
import AetherEngine

/// Plays one Real-Debrid file through AetherEngine, with a diagnostics panel:
/// what the file is, what the engine chose, and the tracks. For testing formats, not for looks.
struct PlayerScreen: View {
    let engine: AetherEngine
    @State var torrent: RD.Torrent
    /// Set when the file came from test 2: the steps before the player, and the episode to play in a pack.
    var instant: InstantPlay.Result? = nil
    @State private var playSteps: [(String, Double)] = []
    /// Other copies of the same title in the library (1080p and 4K), to switch to without leaving.
    @State var others: [RD.Torrent] = []
    @Environment(\.dismiss) private var dismiss
    @State private var switchTime: Double?
    @State private var switching = false

    @State private var state: PlaybackState = .idle
    @State private var time: Double = 0
    @State private var duration: Double = 0
    @State private var source: VideoFormat = .sdr
    @State private var output: VideoFormat = .sdr
    @State private var audio: [TrackInfo] = []
    @State private var subs: [TrackInfo] = []
    @State private var activeAudio: Int?
    @State private var activeSub: Int?
    @State private var decoder: String?
    @State private var cues: [SubtitleCue] = []
    @State private var stream: RD.Unrestricted?
    @State private var problem: String?
    @State private var started = Date()
    @State private var firstFrame: Double?
    @State private var hud = true
    @State private var originalLanguage: String?
    @State private var openSubs: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AetherPlayerSurface(engine: engine).ignoresSafeArea()
            subtitleLayer
            if hud { panel.transition(.opacity) }
        }
        .task { await start() }
        .task {
            // DEBUG -switchTo "<part of a name>" -switchAt <seconds>: switch by itself, for the simulator
            let a = ProcessInfo.processInfo.arguments
            guard let i = a.firstIndex(of: "-switchTo"), i + 1 < a.count,
                  let target = others.first(where: { $0.filename.localizedCaseInsensitiveContains(a[i + 1]) }) else { return }
            let at = a.firstIndex(of: "-switchAt").flatMap { $0 + 1 < a.count ? Double(a[$0 + 1]) : nil } ?? 20
            while time < at { try? await Task.sleep(for: .milliseconds(250)) }
            await switchTo(target)
        }
        .onDisappear { engine.stop() }
        .onReceive(engine.$state) { s in
            state = s
            if s == .playing, firstFrame == nil {
                firstFrame = Date().timeIntervalSince(started)
                Task { await applyLanguageRule() }
            }
        }
        .onReceive(engine.clock.$currentTime) { time = $0 }
        .onReceive(engine.$duration) { duration = $0 }
        .onReceive(engine.$sourceVideoFormat) { source = $0 }
        .onReceive(engine.$videoFormat) { output = $0 }
        .onReceive(engine.$audioTracks) { audio = $0 }
        .onReceive(engine.$subtitleTracks) { subs = $0 }
        .onReceive(engine.$activeAudioTrackIndex) { activeAudio = $0 }
        .onReceive(engine.$activeSubtitleTrackIndex) { activeSub = $0 }
        .onReceive(engine.$activeAudioDecoder) { decoder = $0 }
        .onReceive(engine.$subtitleCues) { cues = $0 }
        #if os(tvOS)
        .onPlayPauseCommand { state == .playing ? engine.pause() : engine.play() }
        .onMoveCommand { d in
            switch d {
            case .left: Task { await engine.seek(to: max(0, time - 10)) }
            case .right: Task { await engine.seek(to: time + 10) }
            case .up, .down: withAnimation { hud.toggle() }
            default: break
            }
        }
        .onExitCommand { dismiss() }
        #endif
    }

    /// Adam's rule (2026-12-12): always the original language's audio, always with full English subtitles
    /// (never a forced, signs-only track). Original language from TMDB; English when unknown.
    private func applyLanguageRule() async {
        let found = await TMDBLang.match(for: stream?.filename ?? torrent.filename)
        let original = found?.language ?? "en"
        originalLanguage = original
        let wanted = audio.filter { TMDBLang.same($0.language, original) && !$0.isCommentary }
        if let current = audio.first(where: { $0.id == activeAudio }), !TMDBLang.same(current.language, original),
           let best = wanted.max(by: { ($0.channels, $0.isAtmos ? 1 : 0) < ($1.channels, $1.isAtmos ? 1 : 0) }) {
            engine.selectAudioTrack(index: best.id)
        }
        let english = subs.filter { TMDBLang.same($0.language, "en") && !$0.isForced }
        // full English, not SDH when there is a plain one
        if let t = english.first(where: { !$0.isHearingImpaired }) ?? english.first {
            engine.selectSubtitleTrack(index: t.id)
        } else if let found, let stream, let url = URL(string: stream.download) {
            // none in the file: OpenSubtitles, matched to this release when it can be
            let name = stream.filename.uppercased()
            let se = name.firstMatch(of: /S(\d{1,2})E(\d{1,3})/)
            do {
                if let sub = try await OpenSubs.find(tmdbID: found.id, imdb: found.imdb, isShow: found.isShow, season: se.flatMap { Int($0.1) }, episode: se.flatMap { Int($0.2) },
                                                     stream: url, size: stream.filesize) {
                    engine.selectSidecarSubtitle(url: sub.url)
                    openSubs = (sub.byHash ? "OpenSubtitles, same release" : "OpenSubtitles") + "  ·  " + String(sub.release.prefix(60))
                    playSteps += sub.steps.map { ("Subtitles: " + $0.0, $0.1) }
                } else { openSubs = "OpenSubtitles: none found" }
            } catch { openSubs = error.localizedDescription }
        }
    }

    /// Same moment, other copy: note the position, get the other stream, load it there.
    private func switchTo(_ t: RD.Torrent) async {
        let at = time
        let began = Date()
        switching = true
        do {
            let s = try await RD.stream(for: t)
            guard let url = URL(string: s.download) else { return }
            others = others.filter { $0.id != t.id } + [torrent]
            torrent = t
            stream = s
            firstFrame = nil
            started = Date()
            try await engine.load(url: url, startPosition: at)
            engine.play()
            while state != .playing { try? await Task.sleep(for: .milliseconds(50)) }
            switchTime = Date().timeIntervalSince(began)
        } catch {
            problem = "Switch failed: \(error)"
        }
        switching = false
    }

    private func start() async {
        started = Date()
        do {
            let t0 = Date()
            let s = try await RD.stream(for: torrent, match: instant?.match)
            playSteps = (instant?.steps ?? []) + [("Stream link (unrestrict)", Date().timeIntervalSince(t0))]
            stream = s
            guard let url = URL(string: s.download) else { return }
            try await engine.load(url: url)
            engine.play()
        } catch {
            problem = "\(error)"
        }
    }

    /// Text cues drawn plainly; bitmap cues (PGS, VobSub) as their images.
    @ViewBuilder private var subtitleLayer: some View {
        let now = cues.filter { $0.startTime <= time && time <= $0.endTime }
        VStack {
            Spacer()
            ForEach(now) { c in
                switch c.body {
                case .text(let t):
                    Text(t).font(.system(size: 40, weight: .semibold)).multilineTextAlignment(.center)
                        .foregroundStyle(.white).shadow(color: .black, radius: 3)
                case .image:
                    Text("[bitmap subtitle]").font(.caption).foregroundStyle(.yellow)
                @unknown default:
                    EmptyView()
                }
            }
        }
        .padding(.bottom, 80)
        .allowsHitTesting(false)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(stream?.filename ?? torrent.filename).font(.headline).lineLimit(2)
            Group {
                row("State", "\(state)" + (firstFrame.map { String(format: "  ·  first frame %.1f s", $0) } ?? "")
                    + (switching ? "  ·  switching…" : "") + (switchTime.map { String(format: "  ·  last switch %.1f s", $0) } ?? ""))
                row("Time", "\(fmt(time)) / \(fmt(duration))")
                row("Video", "source \(source)  →  output \(output)")
                row("Audio", "\(decoder ?? "-")  ·  " + (audio.first { $0.id == activeAudio }.map(describe) ?? "-"))
                row("Subtitle", (openSubs ?? subs.first { $0.id == activeSub }.map(describe) ?? "off") + "  ·  original language \(originalLanguage ?? "?")")
                if !playSteps.isEmpty {
                    let total = playSteps.reduce(0) { $0 + $1.1 } + (firstFrame ?? 0)
                    row("Instant", String(format: "%.1f s from the words to the picture", total) + (instant.map { "  ·  source \($0.tried) of the list" } ?? ""))
                    ForEach(Array(playSteps.enumerated()), id: \.offset) { _, st in row("", String(format: "%5.2f s  ", st.1) + st.0) }
                    row("", String(format: "%5.2f s  ", firstFrame ?? 0) + "Load and first frame")
                }
                if let problem { Text(problem).foregroundStyle(.red).lineLimit(4) }
            }
            .font(.system(size: 22, design: .monospaced))
            HStack(spacing: 20) {
                Button(state == .playing ? "Pause" : "Play") { state == .playing ? engine.pause() : engine.play() }
                Button("−10 s") { Task { await engine.seek(to: max(0, time - 10)) } }
                Button("+10 s") { Task { await engine.seek(to: time + 10) } }
                Menu("Audio (\(audio.count))") {
                    ForEach(audio) { t in Button(describe(t)) { engine.selectAudioTrack(index: t.id) } }
                }
                Menu("Subtitles (\(subs.count))") {
                    Button("Off") { engine.clearSubtitle() }
                    ForEach(subs) { t in Button(describe(t)) { engine.selectSubtitleTrack(index: t.id) } }
                }
                if !others.isEmpty {
                    Menu("Switch (\(others.count))") {
                        ForEach(others) { o in Button(LibraryList.kind(o.filename) + "  ·  " + o.filename) { Task { await switchTo(o) } } }
                    }
                }
                Button("Hide") { withAnimation { hud = false } }
                Button("Close") { dismiss() }
            }
        }
        .padding(36)
        .frame(maxWidth: 1400, alignment: .leading)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 24))
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) { Text(k).foregroundStyle(.secondary).frame(width: 150, alignment: .leading); Text(v).lineLimit(2) }
    }
    private func describe(_ t: TrackInfo) -> String {
        var s = [t.language ?? "und", t.codec]
        if t.channels > 0 { s.append("\(t.channels)ch") }
        if t.isAtmos { s.append("Atmos") }
        if t.isDTSX { s.append("DTS:X") }
        if t.isForced { s.append("forced") }
        if !t.name.isEmpty { s.append(t.name) }
        return s.joined(separator: " · ")
    }
    private func fmt(_ s: Double) -> String {
        guard s.isFinite, s >= 0 else { return "--:--" }
        let i = Int(s); return String(format: "%d:%02d:%02d", i / 3600, (i / 60) % 60, i % 60)
    }
}
