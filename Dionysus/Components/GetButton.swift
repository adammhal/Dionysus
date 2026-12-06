import SwiftUI

/// App Store style Get: a capsule that shrinks into a ring, fills with wine, then turns into a check.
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
                    ZStack {
                        Circle().fill(Color.white.opacity(0.12))
                        WineFill(progress: p).clipShape(Circle()).padding(3)
                        Circle().trim(from: 0, to: max(0.04, p)).stroke(Theme.ink, style: StrokeStyle(lineWidth: 2.4, lineCap: .round)).rotationEffect(.degrees(-90))
                        Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.ink)
                    }
                case .done:
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.ivyInk)
                case .failed:
                    Image(systemName: "exclamationmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(.white)
                }
            }
            .frame(width: phase == .idle ? 76 : 34, height: 34)
            .background(background, in: Capsule())
        }
        .buttonStyle(.plain)
        .animation(Theme.standard, value: phase)
        .sensoryFeedback(.success, trigger: phase == .done)
    }

    private var background: Color {
        switch phase {
        case .idle: return Color(white: 0.96)
        case .working: return .clear
        case .done: return Theme.ivy
        case .failed: return Theme.danger
        }
    }
}

/// Wine rising in a glass, with a slow wave while it fills.
struct WineFill: View {
    let progress: Double
    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let h = size.height * (1 - progress)
                var p = Path(); p.move(to: CGPoint(x: 0, y: size.height))
                for x in stride(from: 0, through: size.width, by: 1) {
                    p.addLine(to: CGPoint(x: x, y: h + sin(x / size.width * .pi * 2 + t * 2.6) * 1.6))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height)); p.closeSubpath()
                ctx.fill(p, with: .color(Theme.wine))
            }
        }
    }
}

/// Primary capsule button (white), and the glass round button.
struct PrimaryCapsuleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 26).frame(height: 50)
            .background(Color(white: 0.96), in: Capsule())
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
