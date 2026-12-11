import ActivityKit
import Foundation
import UIKit

/// After a Get, if Real-Debrid is still downloading 10 seconds later, a Live Activity takes over.
/// The server pushes progress while the phone is locked; while the app is open it also updates locally.
@MainActor
final class LiveDownloads {
    static let shared = LiveDownloads()
    private let server = "https://dionysus-server-py-production.up.railway.app"
    private var local: [String: Task<Void, Never>] = [:]

    func track(torrentId: String, item: MediaItem, season: Int?, episode: Int?, torrent: Torrent) {
        Task {
            try? await Task.sleep(for: .seconds(10))
            guard ActivityAuthorizationInfo().areActivitiesEnabled,
                  let info = try? await APIService.shared.fetchTorrentInfo(id: torrentId) else { return }
            let state = Self.state(info)
            guard !state.done else { return }  // finished within 10 seconds: no activity needed

            let attrs = DownloadAttributes(
                torrentId: torrentId,
                title: item.title,
                badge: season.map { s in episode.map { "S\(s) E\($0)" } ?? "S\(s)" },
                quality: torrent.quality,
                hdr: Self.hdr(torrent.name),
                poster: await savePoster(item),
                mediaKey: item.key
            )
            do {
                let activity = try Activity.request(attributes: attrs, content: .init(state: state, staleDate: nil), pushType: .token)
                followLocally(activity)
                for await token in activity.pushTokenUpdates {
                    await register(token: token, torrentId: torrentId)
                }
            } catch {
                print("[Live] could not start: \(error)")
            }
        }
    }

    /// Sends the activity's push token to the server, which watches Real-Debrid and pushes updates.
    private func register(token: Data, torrentId: String) async {
        guard let url = URL(string: "\(server)/api/v1/live/start") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        #if DEBUG
        let sandbox = true
        #else
        let sandbox = false
        #endif
        let body: [String: Any] = [
            "push_token": token.map { String(format: "%02x", $0) }.joined(),
            "torrent_id": torrentId,
            "rd_token": SettingsManager.shared.realDebridApiKey,
            "sandbox": sandbox,
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        if let (_, resp) = try? await URLSession.shared.data(for: req), let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            print("[Live] server refused push registration: HTTP \(http.statusCode)")
        }
    }

    /// While the app is running, update from Real-Debrid directly too. The server covers the locked phone.
    private func followLocally(_ activity: Activity<DownloadAttributes>) {
        let id = activity.attributes.torrentId
        local[id]?.cancel()
        local[id] = Task {
            while !Task.isCancelled, activity.activityState == .active {
                try? await Task.sleep(for: .seconds(4))
                guard let info = try? await APIService.shared.fetchTorrentInfo(id: id) else { continue }
                let s = Self.state(info)
                if s.done || s.failed {
                    await activity.end(.init(state: s, staleDate: nil), dismissalPolicy: .after(.now + (s.done ? 300 : 600)))
                    break
                }
                await activity.update(.init(state: s, staleDate: nil))
            }
            local[id] = nil
        }
    }

    #if DEBUG
    /// DEBUG -liveDemo: a fake download that fills over a minute, for the simulator.
    func demo(_ item: MediaItem) {
        Task {
            let attrs = DownloadAttributes(torrentId: "demo", title: item.title, badge: item.isShow ? "S6 E2" : nil, quality: "2160p", hdr: "Vision", poster: await savePoster(item), mediaKey: item.key)
            var s = DownloadAttributes.ContentState(progress: 0.08, speed: 0, seeders: 210, stage: 1, eta: nil)
            guard let a = try? Activity.request(attributes: attrs, content: .init(state: s, staleDate: nil), pushType: nil) else { print("[Live] demo refused"); return }
            try? await Task.sleep(for: .seconds(3))
            for i in 1...20 {
                s.stage = 2; s.progress = min(1, 0.08 + Double(i) * 0.046); s.speed = 18_400_000 + i * 220_000
                s.eta = Int((1 - s.progress) * 120)
                await a.update(.init(state: s, staleDate: nil))
                try? await Task.sleep(for: .seconds(3))
            }
            s.stage = 3; s.progress = 1; s.speed = 0; s.eta = nil
            await a.end(.init(state: s, staleDate: nil), dismissalPolicy: .after(.now + 300))
        }
    }
    #endif

    static func state(_ info: RealDebridTorrentInfo) -> DownloadAttributes.ContentState {
        let stage: Int = switch info.status {
        case "magnet_conversion", "waiting_files_selection": 0
        case "queued": 1
        case "downloading", "compressing", "uploading": 2
        case "downloaded": 3
        case "magnet_error", "error", "virus", "dead": -1
        default: 1
        }
        let p = (info.progress ?? 0) / 100
        let speed = info.speed ?? 0
        let eta = speed > 0 && info.bytes > 0 ? Int(Double(info.bytes) * (1 - p) / Double(speed)) : nil
        var s = DownloadAttributes.ContentState(progress: stage == 3 ? 1 : p, speed: speed, seeders: info.seeders ?? 0, stage: stage, eta: eta)
        if stage == -1 {
            let problem = APIError.torrentFailed(status: info.status).problem
            s.problemTitle = problem.title
            s.problemDetail = problem.detail
        }
        return s
    }

    static func hdr(_ name: String) -> String? {
        let n = name.uppercased()
        if n.contains(".DV.") || n.contains(" DV ") || n.contains("DOVI") || n.contains("DOLBY.VISION") || n.contains("DOLBY VISION") { return "Vision" }
        if n.contains("HDR10+") || n.contains("HDR10PLUS") { return "HDR10+" }
        if n.contains("HDR") { return "HDR" }
        return nil
    }

    /// A small poster in the App Group, so the widget can show it (widgets can't fetch images).
    private func savePoster(_ item: MediaItem) async -> String? {
        guard let src = tmdbURL(item.posterPath, "w185"),
              let (data, _) = try? await URLSession.shared.data(from: src),
              let img = UIImage(data: data),
              let dir = LiveShared.container?.appendingPathComponent("live-posters") else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let small = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 180)).image { _ in img.draw(in: CGRect(x: 0, y: 0, width: 120, height: 180)) }
        let name = "\(item.key).jpg"
        guard let jpg = small.jpegData(compressionQuality: 0.8) else { return nil }
        try? jpg.write(to: dir.appendingPathComponent(name))
        return name
    }
}
