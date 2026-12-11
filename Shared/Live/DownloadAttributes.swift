#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import Foundation

/// A Real-Debrid download on the Lock Screen and in the Dynamic Island.
/// The server pushes ContentState with the same keys (dionysus-server-py/live_activity.py).
struct DownloadAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var progress: Double
        var speed: Int
        var seeders: Int
        /// 0 found, 1 queued, 2 downloading, 3 ready, -1 failed.
        var stage: Int
        var eta: Int?
        var problemTitle: String?
        var problemDetail: String?

        var done: Bool { stage == 3 }
        var failed: Bool { stage == -1 }
    }

    var torrentId: String
    var title: String
    /// "S6 E2", "S6" or nil for a movie.
    var badge: String?
    var quality: String?
    /// "Vision", "HDR10+", "HDR" or nil.
    var hdr: String?
    /// Poster file name in the shared App Group container.
    var poster: String?
    var mediaKey: String
}

enum LiveShared {
    static let group = "group.adammmhal.Dionysus"
    static var container: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) }
    static func posterURL(_ name: String) -> URL? { container?.appendingPathComponent("live-posters").appendingPathComponent(name) }

    static func speed(_ bytes: Int) -> String {
        let f = ByteCountFormatter(); f.countStyle = .binary; f.allowedUnits = [.useKB, .useMB, .useGB]
        return f.string(fromByteCount: Int64(bytes)) + "/s"
    }

    static func eta(_ seconds: Int) -> String {
        if seconds >= 3600 { return "\(seconds / 3600)h \(seconds % 3600 / 60)m" }
        if seconds >= 60 { return "\(seconds / 60):\(String(format: "%02d", seconds % 60))" }
        return "0:\(String(format: "%02d", seconds))"
    }
}
#endif
