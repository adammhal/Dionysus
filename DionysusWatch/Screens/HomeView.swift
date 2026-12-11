import SwiftUI

/// One big wine button. Speak a title; the watch does the rest.
struct HomeView: View {
    @Environment(WatchState.self) private var state
    @State private var pulse = false
    @State private var voice = VoiceCapture.shared

    var body: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            if voice.phoneReady || voice.phase != .idle {
                // our own ears: tap, talk, pause (or tap again)
                Button { listen() } label: {
                    Orb(searching: state.thinking || voice.phase == .finishing, listening: voice.phase == .listening, level: voice.level)
                        .frame(width: 104, height: 104)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .handGestureShortcut(.primaryAction)
                .disabled(state.thinking)
                .accessibilityLabel(voice.phase == .listening ? "Stop listening" : "Ask Dionysus")
            } else {
                // no phone nearby: Apple's dictation sheet
                TextFieldLink(prompt: Text("Add Game of Thrones")) {
                    Orb(searching: state.thinking)
                    .frame(width: 104, height: 104)
                    .contentShape(Circle())
                } onSubmit: { text in
                    Haptic.start()
                    state.run(text)
                }
                .buttonStyle(.plain)
                .handGestureShortcut(.primaryAction)
                .disabled(state.thinking)
                .accessibilityLabel("Ask Dionysus")
            }

            if voice.phase != .idle {
                // the words, as they are said
                Text(voice.text.isEmpty ? " " : voice.text)
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center).lineLimit(2)
                    .contentTransition(.interpolate)
                    .animation(.easeOut(duration: 0.18), value: voice.text)
                    .frame(height: 40).padding(.horizontal, 8)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            } else {
                heardChip
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background {
            ZStack { Color.black; StagePool(strength: 0.9).frame(width: 250, height: 170) }.ignoresSafeArea()
        }
        .overlay { OrbOpening(item: state.opening) }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                GrapeMark(color: Theme.lamp).frame(width: 20, height: 20).accessibilityLabel("Dionysus")
            }
        }
        .task { await LibraryStore.shared.refresh() }
        .animation(Theme.morph, value: state.thinking)
        .animation(Theme.standard, value: state.heard)
        .animation(Theme.standard, value: state.missed)
        .onChange(of: state.thinking) { _, on in
            if on { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { pulse = true } }
            else { withAnimation(Theme.standard) { pulse = false } }
        }
    }

    private func listen() {
        if voice.phase == .listening { voice.stop(); Haptic.tap(); return }
        Haptic.start()
        voice.start { words in
            let w = words.trimmingCharacters(in: .whitespaces)
            if w.isEmpty { Haptic.fail() } else { state.run(w) }
        }
    }

    /// The library, one tap away. When nothing matched, what was heard shows above it with a red cross.
    @ViewBuilder private var heardChip: some View {
        VStack(spacing: 4) {
            if state.missed, let heard = state.heard {
                HStack(spacing: 4) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.danger)
                    Text(heard.capitalized).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink2).lineLimit(1)
                }
                .transition(.opacity)
            }
            NavigationLink(value: WatchRoute.library) {
                HStack(spacing: 5) {
                    Image(systemName: "square.stack.fill").font(.system(size: 11, weight: .semibold))
                    Text("Library").font(.system(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 14).frame(height: 30)
                .foregroundStyle(Theme.ink)
                .glassEffect(.regular, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}
