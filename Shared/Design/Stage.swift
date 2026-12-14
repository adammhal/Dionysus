import SwiftUI

// Theatre: the dark is the house, whatever has focus is lit, one soft pool of warm light is the signature,
// wine is the action, ivy means it's yours.
extension Theme {
    /// Warm tungsten: the stage light.
    /// No gold anywhere (v1.7 item 14, 2026-12-13): the colourless fallback is a warm off-white.
    static let lamp = Color(red: 236 / 255, green: 228 / 255, blue: 214 / 255)
}

/// One soft pool of warm light. No rays. Sized by its frame.
struct StagePool: View {
    var strength: Double = 1
    var body: some View {
        EllipticalGradient(stops: [
            .init(color: Theme.lamp.opacity(0.26 * strength), location: 0),
            .init(color: Theme.lamp.opacity(0.08 * strength), location: 0.55),
            .init(color: Theme.lamp.opacity(0), location: 1),
        ], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
        .blendMode(.screen)
        .allowsHitTesting(false)
    }
}

private struct StageFocusKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
extension EnvironmentValues {
    /// Set by a horizontal shelf: the leading inset where the item in focus snaps. Nil means no stage focus.
    var stageFocusInset: CGFloat? { get { self[StageFocusKey.self] } set { self[StageFocusKey.self] = newValue } }
}

/// In a shelf, the item that has snapped into focus is lit and lifts a little; its neighbours sit in the wings at half light.
struct StageFocus: ViewModifier {
    @Environment(\.stageFocusInset) private var inset
    func body(content: Content) -> some View {
        if let inset {
            content.visualEffect { c, proxy in
                let f = proxy.frame(in: .scrollView(axis: .horizontal))
                let lit = max(0, 1 - abs(f.minX - inset) / max(f.width, 1))
                return c.brightness(-0.3 * (1 - lit)).saturation(0.68 + 0.32 * lit).offset(y: -4 * lit)
            }
        } else {
            content
        }
    }
}

extension View {
    func stageFocus() -> some View { modifier(StageFocus()) }
}

/// A selected tab or season: the underline glows like a footlight.
struct Footlight: View {
    var body: some View {
        Capsule().fill(Theme.lamp).frame(height: 2)
            .shadow(color: Theme.lamp.opacity(0.65), radius: 6)
    }
}

/// Status as a lit dot, never as text alone.
struct LampDot: View {
    var color: Color = Theme.ivy
    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8).shadow(color: color.opacity(0.8), radius: 4)
    }
}
