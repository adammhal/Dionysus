import SwiftUI

/// Get, Theatre: the capsule counts while the row lights up (see SourceRowLight); done, it becomes an ivy check.
struct GetButton: View {
    enum Phase: Equatable { case idle, working(Double), done, failed }
    let phase: Phase
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                switch phase {
                case .idle:
                    Text("Get").font(.system(size: 15, weight: .bold)).foregroundStyle(.black).transition(.opacity)
                case .working(let p):
                    Text("\(Int((p * 100).rounded()))%").font(.system(size: 14, weight: .bold)).monospacedDigit()
                        .foregroundStyle(Theme.ink).contentTransition(.numericText(value: p))
                case .done:
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.ivyInk)
                case .failed:
                    Image(systemName: "exclamationmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(.white)
                }
            }
            .frame(width: phase == .idle || isWorking ? 76 : 34, height: 34)
            .background(background, in: Capsule())
        }
        .buttonStyle(.plain)
        .animation(Theme.standard, value: phase)
        .sensoryFeedback(.success, trigger: phase == .done)
    }

    private var isWorking: Bool { if case .working = phase { return true } else { return false } }

    private var background: Color {
        switch phase {
        case .idle: return Color(white: 0.96)
        case .working: return Color.white.opacity(0.12)
        case .done: return Theme.ivy
        case .failed: return Theme.danger
        }
    }
}

/// The Light Get: wine light sweeps across the source row with the real steps; done, the row glows ivy and fades.
struct SourceRowLight: View {
    let phase: GetButton.Phase
    @State private var glow = 0.0
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                if case .working(let p) = phase {
                    LinearGradient(stops: [.init(color: Theme.wine.opacity(0.24), location: 0), .init(color: Theme.wine.opacity(0.10), location: 0.85), .init(color: Theme.wine.opacity(0), location: 1)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * min(1, p) + 24)
                        .animation(.linear(duration: 0.2), value: p)
                }
                Theme.ivy.opacity(glow)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: phase == .done) { _, done in
            guard done else { return }
            glow = 0.18
            withAnimation(.easeOut(duration: 1.2).delay(0.15)) { glow = 0 }
        }
    }
}

/// Primary capsule button (white), and the glass round button.
struct PrimaryCapsuleStyle: ButtonStyle {
    var wine = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(wine ? .white : .black)
            .padding(.horizontal, 26).frame(height: 50)
            .background(wine ? Theme.wine : Color(white: 0.96), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct GlassCircle: View {
    let systemName: String
    var size: CGFloat = 50
    var body: some View {
        Image(systemName: systemName).font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(Theme.ink)
            .frame(width: size, height: size)
            .glassEffect(.regular.interactive(), in: Circle())
    }
}
