import SwiftUI
import UIKit
import AVKit

struct Shimmer: ViewModifier {
    @State private var phase: CGFloat = -2.0
    func body(content: Content) -> some View {
        content
            .overlay(
                LinearGradient(
                    gradient: Gradient(stops: [
                        .init(color: .black.opacity(0.6), location: phase),
                        .init(color: .white.opacity(0.3), location: phase + 0.1),
                        .init(color: .black.opacity(0.6), location: phase + 0.2)
                    ]),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .animation(.linear(duration: 1.5).repeatForever(autoreverses: false), value: phase)
            )
            .onAppear { phase = 2.0 }
    }
}

extension View {
    func shimmering() -> some View {
        self.modifier(Shimmer())
    }
}
