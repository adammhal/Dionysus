import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Design language v1.7 items 5 and 6 (Adam approved 2026-12-13), from the R27 board's reference code.
// A title's accent is the colour of its logo, made safe; the background field takes the art's colours, made safe.

#if canImport(UIKit)
enum OK {
    static func lin(_ c: Double) -> Double { let c = c / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    static func srgb(_ c: Double) -> Double { 255 * (c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055) }
    static func lab(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let r = lin(r), g = lin(g), b = lin(b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s)
    }
    static func rgb(_ L: Double, _ A: Double, _ B: Double) -> (Double, Double, Double) {
        let l = pow(L + 0.3963377774 * A + 0.2158037573 * B, 3), m = pow(L - 0.1055613458 * A - 0.0638541728 * B, 3)
        let s = pow(L - 0.0894841775 * A - 1.291485548 * B, 3)
        return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s)
    }
    /// The colourless fallback (v1.7 item 14): warm off-white; its keys a neutral warm glass. The name stays for its callers.
    static let gold: (Double, Double, Double) = (236, 228, 214)
    static let warmGlass: (Double, Double, Double) = (87, 82, 75)
    static var goldHue: Double { let (_, a, b) = lab(gold.0, gold.1, gold.2); return atan2(b, a) }

    /// A hue at a fixed lightness and a chroma band, pulled in until it fits the screen's gamut.
    static func tone(hue h: Double, L: Double, chroma c0: Double, shrink: Double) -> (Double, Double, Double)? {
        var c = c0
        for _ in 0..<14 {
            let o = rgb(L, c * cos(h), c * sin(h))
            if [o.0, o.1, o.2].allSatisfy({ $0 >= -0.001 && $0 <= 1.001 }) {
                return (srgb(min(1, max(0, o.0))), srgb(min(1, max(0, o.1))), srgb(min(1, max(0, o.2))))
            }
            c *= shrink
        }
        return nil
    }
    static func color(_ c: (Double, Double, Double)) -> Color { Color(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255) }

    /// The accent: the hue at OKLCH L 0.84, C 0.075–0.14.
    static func accent(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let (_, A, B) = lab(r, g, b)
        return tone(hue: atan2(B, A), L: 0.84, chroma: min(0.14, max(0.075, hypot(A, B))), shrink: 0.9) ?? gold
    }
    /// A field dot: L 0.78–0.88 following the art's light, C 0.045–0.12; grey art falls to the gold hue.
    /// A key's fill: the logo's own colour, kept deep (OKLCH L 0.48–0.66, C 0.08–0.18) so the key reads as the logo,
    /// not a pale wash of it (Adam, 2026-12-13: the Breaking Bad Play was far lighter than its dark green logo).
    static func key(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let (L, A, B) = lab(r, g, b)
        return tone(hue: atan2(B, A), L: min(0.66, max(0.48, L)), chroma: min(0.18, max(0.08, hypot(A, B))), shrink: 0.9) ?? warmGlass
    }
    static func safe(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let (L, A, B) = lab(r, g, b), C = hypot(A, B)
        var h = atan2(B, A), c = min(0.12, max(0.045, C * 1.15))
        if C < 0.035 { h = goldHue; c = 0.018 }
        let Ls = 0.78 + 0.10 * min(1, max(0, L / 0.9))
        return tone(hue: h, L: Ls, chroma: c, shrink: 0.85) ?? gold
    }
}

@MainActor
enum Accent {
    private static var cache: [String: Color] = [:]
    private static var palettes: [String: FieldPalette] = [:]

    /// A title's accent (v1.7 item 5): its logo's main saturated hue (at least 4% coloured ink); a white or black
    /// logo falls back to the art's main hue; then gold. Cached per title, so nothing changes colour on screen.
    static func of(_ item: MediaItem) async -> Color {
        if let c = cache[item.key] { return c }
        let logo = await MediaDetailsService.shared.extras(for: item).logoPath
        var raw = await hue(logo.flatMap { tmdbURL($0, "w300") }, logo: true)
        if raw == nil { raw = await hue(tmdbURL(item.backdropPath ?? item.posterPath, "w300"), logo: false) }
        let c = raw.map { OK.color(OK.accent($0.0, $0.1, $0.2)) } ?? Theme.lamp
        if let raw { keys[c] = OK.color(OK.key(raw.0, raw.1, raw.2)) }
        cache[item.key] = c
        return c
    }
    static func cached(_ item: MediaItem) -> Color? { cache[item.key] }
    /// The key fill that goes with a title colour from `of` (the same logo, kept deep).
    private static var keys: [Color: Color] = [:]
    static func key(for tint: Color) -> Color { keys[tint] ?? (tint == Theme.lamp ? OK.color(OK.warmGlass) : tint) }

    /// A watched dot (v1.7 item 14): white mixed 25% toward the art colour, so it keeps the film's colour and still
    /// reads over video of that colour. Unwatched dots stay the art colour at 45%.
    nonisolated static func lit(_ art: Color) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(art).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: (242 + (r * 255 - 242) * 0.25) / 255, green: (239 + (g * 255 - 239) * 0.25) / 255,
                     blue: (234 + (b * 255 - 234) * 0.25) / 255).opacity(0.95)
    }

    /// The player's accent (v1.7 item 11, corrected 2026-12-13): the art's main saturated hue, the same art its
    /// background dots come from; never the logo. No saturated hue: gold.
    private static var artCache: [String: Color] = [:]
    static func ofArt(_ item: MediaItem) async -> Color {
        if let c = artCache[item.key] { return c }
        let raw = await hue(tmdbURL(item.backdropPath ?? item.posterPath, "w300"), logo: false)
        let c = raw.map { OK.color(OK.accent($0.0, $0.1, $0.2)) } ?? Theme.lamp
        artCache[item.key] = c
        return c
    }
    static func cachedArt(_ item: MediaItem) -> Color? { artCache[item.key] }

    private static func hue(_ url: URL?, logo: Bool) async -> (Double, Double, Double)? {
        guard let url, let (data, _) = try? await URLSession.shared.data(from: url), let cg = UIImage(data: data)?.cgImage else { return nil }
        let W = logo ? 96 : 40, H = logo ? 48 : 40, bpr = W * 4
        var px = [UInt8](repeating: 0, count: H * bpr)
        guard let ctx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: bpr, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if logo {
            let a = Double(cg.width) / Double(max(1, cg.height)), w = min(Double(W), Double(H) * a), h = w / a
            ctx.draw(cg, in: CGRect(x: (Double(W) - w) / 2, y: (Double(H) - h) / 2, width: w, height: h))
        } else { ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H)) }
        var w = [Double](repeating: 0, count: 24), rs = w, gs = w, bs = w
        var ink = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            let al = Double(px[i + 3])
            if logo && al < 140 { continue }
            ink += 1
            // premultiplied: undo for the colour
            let k = al > 0 ? 255 / al : 1
            let r = min(1, Double(px[i]) * k / 255), g = min(1, Double(px[i + 1]) * k / 255), b = min(1, Double(px[i + 2]) * k / 255)
            let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn, s = mx > 0 ? d / mx : 0
            if s < 0.22 || mx < 0.18 || mx > 0.99 { continue }
            var h = 0.0
            if d > 0 { h = mx == r ? (g - b) / d : mx == g ? 2 + (b - r) / d : 4 + (r - g) / d }
            h = (h / 6).truncatingRemainder(dividingBy: 1); if h < 0 { h += 1 }
            let kk = min(23, Int(h * 24)), wt = logo ? s : s * s * (1 - abs(mx - 0.62))
            w[kk] += wt; rs[kk] += r * wt; gs[kk] += g * wt; bs[kk] += b * wt
        }
        var best = 0, bw = 0.0
        for k in 0..<24 { let f = w[k] + 0.5 * (w[(k + 23) % 24] + w[(k + 1) % 24]); if f > bw { bw = f; best = k } }
        let enough = logo ? ink > 30 && bw > Double(ink) * 0.04 : w[best] > 0.6
        guard enough, w[best] > 0 else { return nil }
        return (rs[best] / w[best] * 255, gs[best] / w[best] * 255, bs[best] / w[best] * 255)
    }

    /// The background field's colours (v1.7 item 6): a grid of the art made safe, then gathered into a few tones
    /// so the field still draws in a handful of fills.
    static func palette(_ path: String?) async -> FieldPalette? {
        guard let path else { return nil }
        if let p = palettes[path] { return p }
        guard let url = tmdbURL(path, "w300"), let (data, _) = try? await URLSession.shared.data(from: url), let cg = UIImage(data: data)?.cgImage else { return nil }
        let p = FieldPalette.make(cg)
        palettes[path] = p
        return p
    }
}

/// The art as a 32×18 grid of safe colours, each cell pointing at one of 6 tones.
struct FieldPalette: Sendable {
    let tones: [SIMD3<Float>]     // 0–1 rgb
    let cells: [UInt8]            // 32×18, row-major from the top
    static let cols = 32, rows = 18

    func tone(x: Float, y: Float, width: Float, height: Float) -> Int {
        let c = min(Self.cols - 1, max(0, Int(x / max(1, width) * Float(Self.cols))))
        let r = min(Self.rows - 1, max(0, Int(y / max(1, height) * Float(Self.rows))))
        return Int(cells[r * Self.cols + c])
    }

    static func make(_ cg: CGImage) -> FieldPalette {
        let W = cols, H = rows, bpr = W * 4
        var px = [UInt8](repeating: 0, count: H * bpr)
        if let ctx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: bpr, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        }
        // CoreGraphics rows run bottom-up: flip to top-down
        var safe: [SIMD3<Float>] = []
        for r in 0..<H { for c in 0..<W {
            let i = ((H - 1 - r) * W + c) * 4
            let s = OK.safe(Double(px[i]), Double(px[i + 1]), Double(px[i + 2]))
            safe.append(SIMD3(Float(s.0 / 255), Float(s.1 / 255), Float(s.2 / 255)))
        } }
        // a few tones (k-means, 6 iterations), seeded across the picture
        let k = 6
        var tones = (0..<k).map { safe[$0 * safe.count / k] }
        var assign = [UInt8](repeating: 0, count: safe.count)
        for _ in 0..<6 {
            for (i, v) in safe.enumerated() {
                var best = 0, bd = Float.infinity
                for (j, t) in tones.enumerated() { let d = v - t, dd = (d * d).sum(); if dd < bd { bd = dd; best = j } }
                assign[i] = UInt8(best)
            }
            for j in 0..<k {
                let members = safe.indices.filter { assign[$0] == j }
                if !members.isEmpty { tones[j] = members.reduce(SIMD3<Float>(0, 0, 0)) { $0 + safe[$1] } / Float(members.count) }
            }
        }
        return FieldPalette(tones: tones, cells: assign)
    }
}
#endif
