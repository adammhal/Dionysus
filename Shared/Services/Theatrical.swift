import Foundation

/// Theatre copies are never offered anywhere (Adam, 2026-12-13, spec v1.6): CAM, TS, TC, telesync, telecine,
/// HDCAM and kin, and pre-release copies ("HQ Pre", PreDVD) and screeners (Adam, 2026-12-13: a Spider-Man "HQ Pre" got through). TS and TC count only as tags, never inside a word. Mirrors theatrical.py on the server.
enum Theatrical {
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?:^|[^a-z0-9])(?:hd[-_. ]?cam|cam[-_. ]?rip|camrip|cam|hd[-_. ]?ts|ts[-_. ]?rip|telesync|tele[-_. ]?sync|pdvd|ts|hd[-_. ]?tc|telecine|tele[-_. ]?cine|tc|hqcam|new[-_. ]?source|pre|hq[-_. ]?pre|pre[-_. ]?dvd|predvd|pre[-_. ]?release|hq[-_. ]?ts|hdts|scr|screener|dvdscr)(?:$|[^a-z0-9])"#,
        options: [.caseInsensitive])

    static func matches(_ name: String?) -> Bool {
        guard let name, !name.isEmpty else { return false }
        let n = name.replacingOccurrences(of: "[", with: " ").replacingOccurrences(of: "]", with: " ")
        return pattern.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) != nil
    }
}
