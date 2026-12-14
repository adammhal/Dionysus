import SwiftUI

/// Why something failed, in words a person can act on.
struct Problem: Equatable {
    let icon: String
    let title: String
    let detail: String

    init(icon: String, title: String, detail: String) { self.icon = icon; self.title = title; self.detail = detail }

    init(_ error: Error) {
        if let e = error as? APIError { self = e.problem; return }
        if let u = error as? URLError {
            switch u.code {
            case .notConnectedToInternet, .networkConnectionLost:
                self.init(icon: "wifi.slash", title: "Offline", detail: "No internet connection.")
            case .timedOut:
                self.init(icon: "hourglass", title: "Timed out", detail: "The server took too long. Try again.")
            default:
                self.init(icon: "exclamationmark.triangle.fill", title: "Network error", detail: u.localizedDescription)
            }
            return
        }
        self.init(icon: "exclamationmark.triangle.fill", title: "Something went wrong", detail: error.localizedDescription)
    }
}

/// The problem as its own element: a tinted card with an icon, a title and one line of detail.
struct ProblemCard: View {
    let problem: Problem
    var compact = false
    var body: some View {
        HStack(alignment: .top, spacing: compact ? 8 : 10) {
            Image(systemName: problem.icon)
                .font(.system(size: compact ? 12 : 14, weight: .bold))
                .foregroundStyle(Theme.danger)
                .frame(width: compact ? 24 : 30, height: compact ? 24 : 30)
                .background(Theme.danger.opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(problem.title).font(.system(size: compact ? 13 : 14, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(problem.detail).font(.system(size: compact ? 11 : 12)).foregroundStyle(Theme.ink2)
                    .lineLimit(compact ? 3 : 2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(compact ? 8 : 10)
        .background(Theme.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: compact ? 12 : 14))
        .overlay(RoundedRectangle(cornerRadius: compact ? 12 : 14).strokeBorder(Theme.danger.opacity(0.25), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

extension APIError {
    /// Real-Debrid's error codes, from its API docs, in plain words.
    static func realDebrid(code: Int, raw: String) -> Problem {
        switch code {
        case 8: return Problem(icon: "key.slash.fill", title: "Real-Debrid key rejected", detail: "The API key is invalid or expired. Paste a new one in Settings.")
        case 9: return Problem(icon: "lock.fill", title: "Permission denied", detail: "Real-Debrid refused this action for your account.")
        case 5, 34: return Problem(icon: "speedometer", title: "Too many requests", detail: "Real-Debrid is rate limiting. Wait a few seconds and try again.")
        case 14: return Problem(icon: "lock.fill", title: "Account locked", detail: "Your Real-Debrid account is locked. Check real-debrid.com.")
        case 15, 20: return Problem(icon: "crown.fill", title: "Premium needed", detail: "Torrents need an active Real-Debrid premium plan.")
        case 21: return Problem(icon: "tray.full.fill", title: "Too many downloads", detail: "Real-Debrid has too many active torrents. Delete some in Library.")
        case 22: return Problem(icon: "network.slash", title: "IP not allowed", detail: "Real-Debrid blocked this network (VPN or shared IP).")
        case 23, 36: return Problem(icon: "gauge.with.dots.needle.100percent", title: "Traffic used up", detail: "You've hit Real-Debrid's traffic or fair-use limit.")
        case 24: return Problem(icon: "questionmark.folder.fill", title: "File unavailable", detail: "Real-Debrid can't get this file. Try another source.")
        case 25, -1, 37: return Problem(icon: "server.rack", title: "Real-Debrid is down", detail: "The service is unavailable right now. Try again later.")
        case 29: return Problem(icon: "externaldrive.fill.badge.xmark", title: "Torrent too big", detail: "This torrent is over Real-Debrid's size limit.")
        case 30: return Problem(icon: "link.badge.plus", title: "Bad magnet", detail: "Real-Debrid couldn't read this magnet link. Try another source.")
        case 33: return Problem(icon: "checkmark.circle", title: "Already in Real-Debrid", detail: "This torrent is already active on your account.")
        case 35: return Problem(icon: "nosign", title: "Blocked by Real-Debrid", detail: "This release has a copyright claim. Pick another source.")
        default: return Problem(icon: "exclamationmark.triangle.fill", title: "Real-Debrid error \(code)", detail: raw.replacingOccurrences(of: "_", with: " ").capitalized)
        }
    }

    var problem: Problem {
        switch self {
        case .unauthorized(let s): return Problem(icon: "key.slash.fill", title: "\(s) key rejected", detail: "The API key is invalid or expired. Paste a new one in Settings.")
        case .forbidden(let s): return Problem(icon: "lock.fill", title: "\(s) refused", detail: "Access denied. Check your account or key.")
        case .rateLimited(let s): return Problem(icon: "speedometer", title: "Too many requests", detail: "\(s) is rate limiting. Wait a moment.")
        case .networkUnavailable: return Problem(icon: "wifi.slash", title: "Offline", detail: "No internet connection.")
        case .serverError(let s, 408): return Problem(icon: "hourglass", title: "No peers yet", detail: "\(s) couldn't read this torrent in time. It may be dead; try a cached source.")
        case .serverError(let s, let code): return Problem(icon: "server.rack", title: "\(s) server error", detail: "HTTP \(code). Try again later.")
        case .torrentFailed(let status):
            switch status {
            case "dead": return Problem(icon: "person.slash.fill", title: "Dead torrent", detail: "Nobody is seeding it. Pick another source.")
            case "virus": return Problem(icon: "ladybug.fill", title: "Flagged as malware", detail: "Real-Debrid flagged this release. Pick another source.")
            case "magnet_error": return Problem(icon: "link.badge.plus", title: "Bad magnet", detail: "Real-Debrid couldn't read this magnet link.")
            default: return Problem(icon: "exclamationmark.triangle.fill", title: "Torrent failed", detail: "Real-Debrid reported: \(status).")
            }
        case .infringingFile: return APIError.realDebrid(code: 35, raw: "infringing_file")
        case .realDebridCode(let code, let raw): return APIError.realDebrid(code: code, raw: raw)
        case .notFound: return Problem(icon: "questionmark.circle.fill", title: "Not found", detail: "That item no longer exists.")
        case .decodingFailed, .invalidResponse: return Problem(icon: "exclamationmark.triangle.fill", title: "Unexpected reply", detail: errorDescription ?? "The server sent something unreadable.")
        case .unknown(let code, _): return Problem(icon: "exclamationmark.triangle.fill", title: "Request failed", detail: "HTTP \(code).")
        }
    }
}
