import SwiftUI
import UIKit

// Copied from DesignLab/Sources/PlayerCheck.swift (the Design session's lab, 60 fps on Goobert; copy, never edit
// there): the remote surface and the sheet's pills.

/// The timeline's remote surface. A UIKit view so it can read the Siri Remote's touch surface as a pan
/// (SwiftUI on tvOS has no drag gesture). Horizontal swipes scrub; vertical ones go to the focus engine
/// so a swipe up still reaches the keys. Left/right clicks step, select and play/pause toggle.
struct ScrubSurface: UIViewRepresentable {
    var onPan: (CGFloat, CGFloat) -> Void
    var onArrow: (Int) -> Void
    var onHold: (Int) -> Void
    var onPlayPause: () -> Void
    var onSelect: () -> Void
    /// A click of the touch surface (a press), not a touch tap.
    var onClick: () -> Void
    var onMenu: () -> Bool
    var onDown: () -> Void
    /// The bar gained or lost focus (a key, or a menu the system opened, has it instead).
    var onFocus: (Bool) -> Void = { _ in }
    func makeUIView(context: Context) -> SurfaceView { let v = SurfaceView(); v.h = self; return v }
    func updateUIView(_ v: SurfaceView, context: Context) { v.h = self }
}

final class SurfaceView: UIView, UIGestureRecognizerDelegate {
    var h: ScrubSurface?
    private var lastX: CGFloat = 0
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        pan.delegate = self
        addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap))
        tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        tap.allowedPressTypes = []
        addGestureRecognizer(tap)
        let down = UISwipeGestureRecognizer(target: self, action: #selector(onSwipeDown))
        down.direction = .down
        down.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        addGestureRecognizer(down)
        NotificationCenter.default.addObserver(self, selector: #selector(back), name: UIApplication.didBecomeActiveNotification, object: nil)
    }
    /// Back in the app: focus had been lost, so Back left the app and Play/Pause did nothing. Take it back, and
    /// until then a window-level press catcher hands Back and Play/Pause to the player.
    @objc private func back() {
        installCatcher()
        for d in [0.2, 0.8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in
                guard let self, let w = self.window, !self.isFocused else { return }
                UIFocusSystem.focusSystem(for: w)?.requestFocusUpdate(to: self)
                log("remote: focus back on the bar \(self.isFocused)")
            }
        }
    }
    private var catchers: [UITapGestureRecognizer] = []
    private func installCatcher() {
        guard catchers.isEmpty, let w = window else { return }
        for (t, sel) in [(UIPress.PressType.menu, #selector(caughtMenu)), (.playPause, #selector(caughtPlay))] {
            let g = UITapGestureRecognizer(target: self, action: sel)
            g.allowedPressTypes = [NSNumber(value: t.rawValue)]
            g.delegate = self
            w.addGestureRecognizer(g); catchers.append(g)
        }
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
        // only while nothing of the player holds focus; otherwise the normal path has it
        guard catchers.contains(where: { $0 === g }) else { return true }
        // UIScreen.focusedView asserts on tvOS (it crashed the app on the first press); ask the window's focus system
        guard let w = window, let item = UIFocusSystem.focusSystem(for: w)?.focusedItem else { return true }
        if isFocused { return false }
        if let v = item as? UIView, let root = superview, v.isDescendant(of: root) { return false }
        return true
    }
    @objc private func caughtMenu() { log("remote: Back caught with focus lost"); _ = h?.onMenu() }
    @objc private func caughtPlay() { log("remote: Play/Pause caught with focus lost"); h?.onPlayPause() }
    override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { installCatcher() } }
    override func willMove(toWindow w: UIWindow?) { if w == nil { catchers.forEach { $0.view?.removeGestureRecognizer($0) }; catchers = [] }; super.willMove(toWindow: w) }
    @objc private func onSwipeDown() { h?.onDown() }
    @objc private func onTap() { h?.onSelect() }
    required init?(coder: NSCoder) { fatalError() }
    private var holdWork: DispatchWorkItem?, held = false
    override var canBecomeFocused: Bool { true }
    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        if context.nextFocusedView === self { h?.onFocus(true) } else if context.previouslyFocusedView === self { h?.onFocus(false) }
    }
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let p = g as? UIPanGestureRecognizer else { return true }
        // a tap must not start a scrub: only a real horizontal swipe does
        let v = p.velocity(in: self); return abs(v.x) > abs(v.y) && abs(v.x) > 160
    }
    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        switch g.state {
        case .began: lastX = t.x
        case .changed: let dx = t.x - lastX; lastX = t.x; h?.onPan(dx, g.velocity(in: self).x)
        default: break
        }
    }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var rest = Set<UIPress>()
        for p in presses {
            switch p.type {
            case .leftArrow, .rightArrow:
                // a click steps; holding past 0.35 s starts the run instead
                let d = p.type == .leftArrow ? -1 : 1; held = false
                let w = DispatchWorkItem { [weak self] in self?.held = true; self?.h?.onHold(d) }
                holdWork = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
            case .playPause: h?.onPlayPause()
            case .select: h?.onClick()
            case .menu: if !(h?.onMenu() ?? false) { rest.insert(p) }
            case .downArrow: h?.onDown()
            default: rest.insert(p)
            }
        }
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var rest = Set<UIPress>()
        for p in presses {
            switch p.type {
            case .leftArrow, .rightArrow:
                holdWork?.cancel()
                if !held { h?.onArrow(p.type == .leftArrow ? -1 : 1) }
            case .playPause, .select, .downArrow: break
            case .menu: rest.insert(p)
            default: rest.insert(p)
            }
        }
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }
}

extension View {
    /// tvOS 26: the system glass button on a circle; focus is the system's own lift and light.
    @ViewBuilder func nativeGlassKey() -> some View {
        if #available(tvOS 26, *) { self.buttonStyle(.glass).buttonBorderShape(.circle) }
        else { self.buttonStyle(.bordered).buttonBorderShape(.circle) }
    }
}



/// Facts as small outlined tags in one row.
struct FactRow: View {
    let facts: [String]
    var body: some View {
        HStack(spacing: 10) {
            ForEach(facts, id: \.self) { f in
                Text(f).font(.system(size: 19, weight: .semibold)).foregroundStyle(.white.opacity(0.82))
                    .padding(.horizontal, 12).frame(height: 34)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.28), lineWidth: 1.5))
            }
        }
    }
}

struct TrackLabel: View {
    let track: Track
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(track.title).font(.system(size: 23, weight: .semibold))
            Text(track.sub).font(.system(size: 17, weight: .medium)).opacity(0.62)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }
}

struct OptionLabel: View {
    let name: String, value: String
    var body: some View {
        HStack(spacing: 10) {
            if !name.isEmpty { Text(name).font(.system(size: 21, weight: .medium)).opacity(0.7) }
            Text(value).font(.system(size: 21, weight: .semibold))
        }
        .padding(.horizontal, 18).frame(height: 52)
    }
}

/// The card or chip around a label: chosen or on = Theme.lamp outline and Theme.lamp words; focused = white, lifted.
/// The title's colour for the player's type and keys (v1.7 item 12); its dots stay on the art's.
private struct TitleTintKey: EnvironmentKey { static let defaultValue = Theme.lamp }
extension EnvironmentValues { var titleTint: Color { get { self[TitleTintKey.self] } set { self[TitleTintKey.self] = newValue } } }

struct CardPill: ButtonStyle {
    let on: Bool, dim: Bool
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, on: on, dim: dim) }
    struct Body<L: View>: View {
        let label: L, on: Bool, dim: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.titleTint) private var lamp
        var body: some View {
            label
                .foregroundStyle(focused ? Color.black : on ? lamp : .white.opacity(dim ? 0.35 : 0.85))
                .background(RoundedRectangle(cornerRadius: 16).fill(focused ? Color.white.opacity(0.95) : on ? lamp.opacity(0.12) : .white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(on ? lamp.opacity(focused ? 0.9 : 0.75) : .clear, lineWidth: focused ? 2.5 : 1.5))
                .scaleEffect(focused ? 1.06 : 1)
                .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 16, y: 8)
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: focused)
        }
    }
}

/// A tab: words at rest, a lamp dot under the open one, a white pill when focused.
struct TabPill: ButtonStyle {
    let active: Bool
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, active: active) }
    struct Body<L: View>: View {
        let label: L, active: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.titleTint) private var lamp
        var body: some View {
            label.font(.system(size: 26, weight: .semibold))
                .foregroundStyle(focused ? Color.black : active ? lamp : .white.opacity(0.5))
                .padding(.horizontal, 20).frame(height: 52)
                .background(Capsule().fill(focused ? Color.white.opacity(0.95) : .clear))
                .scaleEffect(focused ? 1.06 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: focused)
        }
    }
}

/// A season chip: a ChipPill that also reports focus, so landing on a season shows its episodes at once (the
/// panel's focus change alone only caught it after leaving the row and coming back).
struct SeasonChip: ButtonStyle {
    let on: Bool
    let focused: () -> Void
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, on: on, focused: focused) }
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let on: Bool, focused: () -> Void
        @Environment(\.isFocused) private var isFocused
        var body: some View {
            ChipPill(on: on, dim: false).makeBody(configuration: configuration)
                .onChange(of: isFocused) { _, f in if f { focused() } }
        }
    }
}

/// A choice: plain words; the chosen one has a lamp dot; focus is a white pill.
struct ChipPill: ButtonStyle {
    let on: Bool, dim: Bool
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, on: on, dim: dim) }
    struct Body<L: View>: View {
        let label: L, on: Bool, dim: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.titleTint) private var lamp
        var body: some View {
            label
            .font(.system(size: 24, weight: on ? .semibold : .medium))
            .foregroundStyle(focused ? Color.black : on ? lamp : .white.opacity(dim ? 0.35 : 0.75))
            .padding(.horizontal, 22).frame(height: 54)
            .background(Capsule().fill(focused ? Color.white.opacity(0.95) : on ? lamp.opacity(0.12) : .clear))
            .overlay(Capsule().strokeBorder(on ? lamp.opacity(focused ? 0.9 : 0.75) : .clear, lineWidth: focused ? 2.5 : 1.5))
            .scaleEffect(focused ? 1.06 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: focused)
        }
    }
}
