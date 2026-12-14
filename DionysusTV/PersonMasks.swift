import SwiftUI
import Vision

/// Person masks for backdrops (R28): Vision's accurate person segmentation, made once per backdrop and kept.
@MainActor
enum PersonMasks {
    private static var cache: [String: PersonMask] = [:]
    private static var raw: [String: (Int, Int, [UInt8], CGSize)] = [:]

    /// The mask for a backdrop drawn to fill `box` (centred), or nil if there are no people or it cannot be made.
    static func mask(for path: String?, box: CGRect) async -> PersonMask? {
        guard let path else { return nil }
        let key = path + "@\(Int(box.minX)),\(Int(box.minY)),\(Int(box.width)),\(Int(box.height))"
        if let m = cache[key] { return m }
        let made: (Int, Int, [UInt8], CGSize)?
        if let r = raw[path] { made = r } else {
            guard let url = tmdbURL(path, "w780") else { return nil }
            let cg: CGImage?
            if let hit = ArtMemo.cache.object(forKey: url as NSURL) { cg = hit.cgImage }
            else if let (d, _) = try? await URLSession.shared.data(from: url) { cg = UIImage(data: d)?.cgImage } else { cg = nil }
            guard let cg else { return nil }
            made = await Task.detached(priority: .utility) { segment(cg) }.value
            if let made { raw[path] = made }
        }
        guard let (w, h, v, size) = made else { return nil }
        // the image fills the box, centred (as Art draws it)
        let s = max(box.width / size.width, box.height / size.height)
        let dw = size.width * s, dh = size.height * s
        let m = PersonMask(width: w, height: h, values: v,
                           frame: CGRect(x: box.minX + (box.width - dw) / 2, y: box.minY + (box.height - dh) / 2, width: dw, height: dh))
        cache[key] = m
        return m
    }

    nonisolated private static func segment(_ cg: CGImage) -> (Int, Int, [UInt8], CGSize)? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .accurate
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let h = VNImageRequestHandler(cgImage: cg)
        guard (try? h.perform([req])) != nil, let buf = req.results?.first?.pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        let w = CVPixelBufferGetWidth(buf), hh = CVPixelBufferGetHeight(buf), row = CVPixelBufferGetBytesPerRow(buf)
        guard let base = CVPixelBufferGetBaseAddress(buf)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var out = [UInt8](repeating: 0, count: w * hh)
        var any = false
        for y in 0..<hh { for x in 0..<w { let v = base[y * row + x]; out[y * w + x] = v; if v > 127 { any = true } } }
        return any ? (w, hh, out, CGSize(width: cg.width, height: cg.height)) : nil
    }
}

/// Reports a view's rect on screen to the field as a quiet zone (no dots over text or pictures, spec §5.4).
struct QuietZone: ViewModifier {
    let id: String
    @Environment(\.homeStage) private var stage
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stage?.text[id] = $0.insetBy(dx: -6, dy: -6) }
            .onDisappear { stage?.text[id] = nil }
    }
}

private struct HomeStageKey: EnvironmentKey { static let defaultValue: FieldStage? = nil }
extension EnvironmentValues { var homeStage: FieldStage? { get { self[HomeStageKey.self] } set { self[HomeStageKey.self] = newValue } } }
extension View { func quietZone(_ id: String) -> some View { modifier(QuietZone(id: id)) } }
