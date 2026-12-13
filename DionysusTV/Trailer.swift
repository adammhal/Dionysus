import SwiftUI
import AVKit
import YouTubeKit

/// Trailers play inside Dionysus (design language v1.6 item 17). The YouTube key comes from TMDB; the device
/// resolves it to direct streams itself (YouTubeKit, local mode), so no trailer byte passes through our server.
/// Resolved streams are cached per key for a few hours.
@MainActor
enum TrailerService {
    struct Streams { let video: URL; let audio: URL?; let at: Date }
    private static var keys: [String: String?] = [:]
    private static var streams: [String: Streams] = [:]

    /// The best trailer key for a title: an official English Trailer first, then any Trailer, then a Teaser.
    static func key(for item: MediaItem) async -> String? {
        if let k = keys[item.key] { return k }
        let videos = (try? await APIService.shared.fetchVideos(for: item.underlyingMedia)) ?? []
        let yt = videos.filter { $0.site == "YouTube" }
        let k = (yt.first { $0.type == "Trailer" } ?? yt.first { $0.type == "Teaser" })?.key
        keys[item.key] = k
        return k
    }

    /// Direct streams for a key: the sharpest picture the player can take natively (mp4, up to 2160p), with its
    /// own audio when the picture is video only.
    static func resolve(_ key: String) async throws -> Streams {
        if let s = streams[key], Date().timeIntervalSince(s.at) < 3 * 3600 { return s }
        let all = try await YouTube(videoID: key, methods: [.local, .remote]).streams
        let native = all.filter { $0.isNativelyPlayable }
        let videos = native.filter { $0.includesVideoTrack && ($0.videoResolution ?? 0) <= 2160 }
            .sorted { ($0.videoResolution ?? 0) > ($1.videoResolution ?? 0) }
        guard let best = videos.first else { throw URLError(.cannotDecodeContentData) }
        var audio: URL?
        if !best.includesAudioTrack {
            audio = native.filter { $0.includesAudioTrack && !$0.includesVideoTrack }
                .max { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }?.url
            // no separate audio the player can take: fall back to the best stream with both
            if audio == nil, let muxed = videos.first(where: { $0.includesAudioTrack }) {
                let s = Streams(video: muxed.url, audio: nil, at: Date()); streams[key] = s; return s
            }
        }
        let s = Streams(video: best.url, audio: audio, at: Date())
        streams[key] = s
        return s
    }

    /// One player item: picture and sound joined when they come apart.
    static func playerItem(_ s: Streams) async throws -> AVPlayerItem {
        guard let a = s.audio else { return AVPlayerItem(url: s.video) }
        let v = AVURLAsset(url: s.video), au = AVURLAsset(url: a)
        let comp = AVMutableComposition()
        let dur = try await v.load(.duration)
        let range = CMTimeRange(start: .zero, duration: dur)
        if let vt = try await v.loadTracks(withMediaType: .video).first,
           let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try t.insertTimeRange(range, of: vt, at: .zero)
        }
        if let at = try await au.loadTracks(withMediaType: .audio).first,
           let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let adur = try await au.load(.duration)
            try t.insertTimeRange(CMTimeRange(start: .zero, duration: min(dur, adur)), of: at, at: .zero)
        }
        return AVPlayerItem(asset: comp)
    }
}

/// Full screen, the system player. Back returns to where you were.
struct TrailerView: View {
    let item: MediaItem
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player {
                SystemPlayer(player: player).ignoresSafeArea()
            } else if failed {
                VStack(spacing: 18) {
                    Image(systemName: "film.stack").font(.system(size: 60)).foregroundStyle(V1.ink3)
                    Text(item.title).font(.system(size: 34, weight: .semibold)).foregroundStyle(V1.ink2)
                }
            } else {
                ProgressView().scaleEffect(1.4)
            }
        }
        .task {
            do {
                guard let key = await TrailerService.key(for: item) else { failed = true; return }
                let s = try await TrailerService.resolve(key)
                let p = AVPlayer(playerItem: try await TrailerService.playerItem(s))
                p.play()
                player = p
            } catch {
                print("[Trailer] \(error)")
                failed = true
            }
        }
        .onDisappear { player?.pause() }
        .onExitCommand { dismiss() }
    }
}

private struct SystemPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let c = AVPlayerViewController(); c.player = player; return c
    }
    func updateUIViewController(_ c: AVPlayerViewController, context: Context) {}
}
