import SwiftUI

/// Dionysus, Theatre: a dark house, warm ivory ink, wine for the action, ivy for yours, lamp (Stage.swift) for focus.
enum Theme {
    static let page = Color(red: 1 / 255, green: 1 / 255, blue: 3 / 255)
    static let tile = Color(red: 11 / 255, green: 11 / 255, blue: 13 / 255)
    static let raised = Color(red: 17 / 255, green: 17 / 255, blue: 19 / 255)
    static let ink = Color(red: 244 / 255, green: 239 / 255, blue: 230 / 255)
    static let ink2 = ink.opacity(0.62)
    static let ink3 = ink.opacity(0.40)
    static let hair = Color.white.opacity(0.08)
    static let wine = Color(red: 196 / 255, green: 66 / 255, blue: 111 / 255)
    static let ivy = Color(red: 111 / 255, green: 211 / 255, blue: 90 / 255)
    static let ivyInk = Color(red: 13 / 255, green: 42 / 255, blue: 6 / 255)
    static let grape = Color(red: 138 / 255, green: 75 / 255, blue: 196 / 255)
    static let danger = Color(red: 1, green: 74 / 255, blue: 89 / 255)

    /// The morph, the sheet entrance and the standard move: springs tuned to the old curves' feel, so every one can
    /// be interrupted and turns round from where it is with its speed (Adam, 2026-12-13: everything interruptible).
    static let morph = Animation.spring(response: 0.46, dampingFraction: 0.92)
    static let enter = Animation.spring(response: 0.38, dampingFraction: 0.86)
    static let standard = Animation.smooth(duration: 0.3)
}

func tmdbURL(_ path: String?, _ size: String = "w780") -> URL? {
    guard let path, !path.isEmpty else { return nil }
    return URL(string: "https://image.tmdb.org/t/p/\(size)\(path)")
}

extension MediaItem {
    var title: String { underlyingMedia.title }
    var posterPath: String? { underlyingMedia.posterPath }
    var backdropPath: String? { underlyingMedia.backdropPath }
    var isShow: Bool { if case .tvShow = self { return true } else { return false } }
    var year: String { (underlyingMedia.releaseDate?.split(separator: "-").first).map(String.init) ?? "" }
    var vote: Double { underlyingMedia.voteAverage }
    /// Stable key that keeps movie and show ids apart.
    var key: String { (isShow ? "tv-" : "mv-") + String(id) }
}

extension Font {
    static let brand = Font.system(size: 13, weight: .semibold)
}
