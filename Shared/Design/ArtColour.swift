import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The art's main colour, design language v1.3 section 4: the strongest saturated hue family in a 40×40 copy of
/// the backdrop, evened out so it always reads as a calm tint behind white words. Cached per image path.
/// Lifted from DesignLab/GlassLab (Palette.primary).
@MainActor
enum ArtColour {
    private static var cache: [String: Color] = [:]

    static func of(_ path: String?) async -> Color {
        guard let path, let url = tmdbURL(path, "w300") else { return Theme.lamp }
        if let c = cache[path] { return c }
        #if canImport(UIKit)
        guard let (data, _) = try? await URLSession.shared.data(from: url), let img = UIImage(data: data), let cg = img.cgImage else { return Theme.lamp }
        let c = primary(cg)
        cache[path] = c
        return c
        #else
        return Theme.lamp
        #endif
    }

    nonisolated static func primary(_ cg: CGImage) -> Color {
        let n = 40, bpr = n * 4
        var px = [UInt8](repeating: 0, count: n * bpr)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: bpr, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Theme.lamp }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        var w = [Double](repeating: 0, count: 24), rs = w, gs = w, bs = w
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
            let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
            let sat = mx > 0 ? d / mx : 0
            if sat < 0.22 || mx < 0.22 || mx > 0.98 { continue }
            var h: Double = 0
            if d > 0 { h = mx == r ? (g - b) / d : mx == g ? 2 + (b - r) / d : 4 + (r - g) / d }
            h = (h / 6).truncatingRemainder(dividingBy: 1); if h < 0 { h += 1 }
            let k = min(23, Int(h * 24)), wt = sat * sat * (1 - abs(mx - 0.62))
            w[k] += wt; rs[k] += r * wt; gs[k] += g * wt; bs[k] += b * wt
        }
        // a hue family is the bucket plus half of each neighbour
        var best = 0, bw = 0.0
        for k in 0..<24 { let f = w[k] + 0.5 * (w[(k + 23) % 24] + w[(k + 1) % 24]); if f > bw { bw = f; best = k } }
        guard w[best] > 0 else { return Theme.lamp }
        let r = rs[best] / w[best], g = gs[best] / w[best], b = bs[best] / w[best]
        // to hue, saturation, brightness, then clamp s .40–.72 and v .62–.86
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h: Double = 0
        if d > 0 { h = mx == r ? (g - b) / d : mx == g ? 2 + (b - r) / d : 4 + (r - g) / d }
        h = (h / 6).truncatingRemainder(dividingBy: 1); if h < 0 { h += 1 }
        let s = mx > 0 ? d / mx : 0
        return Color(hue: h, saturation: min(max(s, 0.4), 0.72), brightness: min(max(mx, 0.62), 0.86))
    }
}
