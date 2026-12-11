import SwiftUI
import AetherEngine

/// Plays one Real-Debrid file through AetherEngine, with a diagnostics panel:
/// what the file is, what the engine chose, and the tracks. For testing formats, not for looks.
struct PlayerScreen: View {
    let engine: AetherEngine
    let torrent: RD.Torrent
    @Environment(\.dismiss) private var dismiss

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

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AetherPlayerSurface(engine: engine).ignoresSafeArea()
            subtitleLayer
            if hud { panel.transition(.opacity) }
        }
        .task { await start() }
        .onDisappear { engine.stop() }
        .onReceive(engine.$state) { s in
            state = s
            if s == .playing, firstFrame == nil {
                firstFrame = Date().timeIntervalSince(started)
                preferEnglish()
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

    /// Dionysus rule under test: English audio when the file has it, whatever its default is.
    /// DEBUG -sub turns on the first subtitle track (English first), to see how it is drawn.
    private func preferEnglish() {
        let english = audio.filter { ["eng", "en"].contains($0.language?.lowercased() ?? "") && !$0.isCommentary }
        if let current = audio.first(where: { $0.id == activeAudio }), !["eng", "en"].contains(current.language?.lowercased() ?? ""),
           let best = english.max(by: { ($0.channels, $0.isAtmos ? 1 : 0) < ($1.channels, $1.isAtmos ? 1 : 0) }) {
            engine.selectAudioTrack(index: best.id)
        }
        if ProcessInfo.processInfo.arguments.contains("-sub"), let t = subs.first(where: { ["eng", "en"].contains($0.language?.lowercased() ?? "") }) ?? subs.first {
            engine.selectSubtitleTrack(index: t.id)
        }
    }

    private func start() async {
        started = Date()
        do {
            let s = try await RD.stream(for: torrent)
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
                row("State", "\(state)" + (firstFrame.map { String(format: "  ·  first frame %.1f s", $0) } ?? ""))
                row("Time", "\(fmt(time)) / \(fmt(duration))")
                row("Video", "source \(source)  →  output \(output)")
                row("Audio", "\(decoder ?? "-")  ·  " + (audio.first { $0.id == activeAudio }.map(describe) ?? "-"))
                row("Subtitle", subs.first { $0.id == activeSub }.map(describe) ?? "off")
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
