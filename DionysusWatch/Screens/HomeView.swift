import SwiftUI

/// One big wine button. Speak a title; the watch does the rest.
struct HomeView: View {
    @Environment(WatchState.self) private var state
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            TextFieldLink(prompt: Text("Add Game of Thrones")) {
                ZStack {
                    Circle().fill(Theme.wine.gradient)
                        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                        .shadow(color: Theme.wine.opacity(0.55), radius: pulse ? 18 : 8)
                        .scaleEffect(state.thinking && pulse ? 1.06 : 1)
                    if state.thinking {
                        GrapeMark(color: .white).frame(width: 46, height: 46)
                            .opacity(pulse ? 1 : 0.55)
                            .transition(.scale.combined(with: .opacity))
                    } else {
                        Image(systemName: "mic.fill").font(.system(size: 38, weight: .semibold))
                            .foregroundStyle(.white)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: 104, height: 104)
                .contentShape(Circle())
            } onSubmit: { text in
                Haptic.start()
                state.run(text)
            }
            .buttonStyle(.plain)
            .disabled(state.thinking)
            .accessibilityLabel("Ask Dionysus")

            heardChip.frame(height: 30)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(Theme.page)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                GrapeMark().frame(width: 22, height: 22).accessibilityLabel("Dionysus")
            }
        }
        .animation(Theme.morph, value: state.thinking)
        .animation(Theme.standard, value: state.heard)
        .animation(Theme.standard, value: state.missed)
        .onChange(of: state.thinking) { _, on in
            if on { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { pulse = true } }
            else { withAnimation(Theme.standard) { pulse = false } }
        }
    }

    /// The last thing heard, as a capsule. Red cross when nothing matched; tap to see it again.
    @ViewBuilder private var heardChip: some View {
        if let heard = state.heard {
            Button {
                if !state.missed { state.path = [.results(heard)] }
            } label: {
                HStack(spacing: 5) {
                    if state.missed {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Theme.danger)
                    }
                    Text(heard.capitalized).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 12).frame(height: 28)
                .foregroundStyle(Theme.ink)
                .glassEffect(.regular, in: Capsule())
            }
            .buttonStyle(.plain)
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        }
    }
}
