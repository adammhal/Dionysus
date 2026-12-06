import SwiftUI

/// Apple TV style format badge: outlined, or solid for the headline format.
struct FormatBadge: View {
    let text: String
    var solid = false
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 6).frame(height: 20)
            .foregroundStyle(solid ? Color.black : Theme.ink2)
            .background(solid ? Theme.ink.opacity(0.9) : .clear, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(solid ? .clear : Theme.ink.opacity(0.32), lineWidth: 1))
    }
}

/// Resolution, the biggest fact about a source.
struct ResolutionBadge: View {
    let quality: String?
    var label: String {
        switch quality ?? "" {
        case "2160p": return "4K"
        case let q where q.hasSuffix("p"): return String(q.dropLast())
        default: return quality ?? "SD"
        }
    }
    var uhd: Bool { quality == "2160p" }
    var body: some View {
        Text(label)
            .font(.system(size: 14, weight: .heavy)).tracking(-0.3)
            .frame(minWidth: 44, minHeight: 26)
            .padding(.horizontal, 6)
            .foregroundStyle(uhd ? Color.black : Theme.ink)
            .background(uhd ? Theme.ink : .clear, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(uhd ? .clear : Theme.ink.opacity(0.7), lineWidth: 1.5))
    }
}

/// Format marks read from a release name. Text marks styled like the Dolby and HDR logos.
struct FormatMarks: View {
    let name: String
    var body: some View {
        let n = name.uppercased()
        HStack(spacing: 6) {
            if n.contains(".DV.") || n.contains(" DV ") || n.contains("DOVI") || n.contains("DOLBY.VISION") || n.contains("DOLBY VISION") { mark("dolby", "Vision") }
            else if n.contains("HDR") { FormatBadge(text: n.contains("HDR10+") || n.contains("HDR10PLUS") ? "HDR10+" : "HDR") }
            if n.contains("ATMOS") { mark("dolby", "Atmos") }
        }
    }
    private func mark(_ icon: String, _ word: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "rectangle.split.2x1.fill").font(.system(size: 9, weight: .bold))
            Text(word).font(.system(size: 11, weight: .bold))
        }
        .foregroundStyle(Theme.ink.opacity(0.78))
    }
}

/// A cached source plays now: ivy circle with a play glyph.
struct InstantBadge: View {
    var body: some View {
        Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
            .foregroundStyle(Theme.ivyInk)
            .frame(width: 26, height: 26).background(Theme.ivy, in: Circle())
            .accessibilityLabel("Cached, plays now")
    }
}

/// Seeders as signal bars.
struct SignalBars: View {
    let seeds: Int
    var level: Int { seeds > 400 ? 4 : seeds > 120 ? 3 : seeds > 30 ? 2 : 1 }
    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1).fill(i <= level ? Theme.ink2 : Theme.ink.opacity(0.18)).frame(width: 4, height: CGFloat(4 + i * 3))
            }
        }
        .frame(height: 16).accessibilityLabel("\(seeds) seeders")
    }
}

/// Done or connected: an ivy circle with a check.
struct DoneDot: View {
    var size: CGFloat = 24
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .heavy))
            .foregroundStyle(Theme.ivyInk).frame(width: size, height: size).background(Theme.ivy, in: Circle())
    }
}

/// Small fact chip on the detail page.
struct FactChip: View {
    var icon: String? = nil
    let text: String
    var positive = false
    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(positive ? Theme.ivy : Theme.ink2) }
            Text(text).font(.system(size: 13, weight: .medium))
        }
        .padding(.horizontal, 11).frame(height: 28)
        .foregroundStyle(positive ? Theme.ivy : Theme.ink)
        .background(positive ? Theme.ivy.opacity(0.12) : Color.white.opacity(0.08), in: Capsule())
    }
}
