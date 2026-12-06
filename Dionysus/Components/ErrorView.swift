import SwiftUI

/// What failed, then one way to try again.
struct ErrorView: View {
    let message: String
    let retryAction: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 26)).foregroundStyle(Theme.danger)
            Text(message).font(.system(size: 14)).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
            Button(action: retryAction) { Image(systemName: "arrow.clockwise") }.buttonStyle(PrimaryCapsuleStyle())
        }
        .padding(32)
    }
}
