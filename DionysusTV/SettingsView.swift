import SwiftUI

/// What is connected. Keys are checked for presence only and never shown.
struct SettingsView: View {
    private var realDebridSet: Bool { !SettingsManager.shared.realDebridApiKey.isEmpty }
    private var tmdbSet: Bool { !SettingsManager.shared.tmdbApiKey.isEmpty }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.page.ignoresSafeArea()
                StagePool(strength: 0.7).frame(width: 1400, height: 800).offset(x: -300, y: -260)
                VStack(alignment: .leading, spacing: 40) {
                    Text("Settings").font(.system(size: 58, weight: .bold)).foregroundStyle(Theme.ink)
                    VStack(spacing: 18) {
                        ServiceRow(name: "Real-Debrid", job: "Downloads and the library", connected: realDebridSet)
                        ServiceRow(name: "TMDB", job: "Titles, posters and art", connected: tmdbSet)
                        ServiceRow(name: "Trakt", job: "Watchlist and up next", connected: TraktService.shared.isAuthenticated)
                    }
                    .frame(maxWidth: 1100)
                    Spacer()
                }
                .padding(.leading, TV.margin).padding(.top, 70)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

/// A service: what it does, and a lit dot when it is connected.
struct ServiceRow: View {
    let name: String
    let job: String
    let connected: Bool

    var body: some View {
        Button {} label: {
            HStack(spacing: 26) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(name).font(.system(size: 32, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text(job).font(.system(size: 24)).foregroundStyle(Theme.ink2)
                }
                Spacer()
                HStack(spacing: 12) {
                    Circle().fill(connected ? Theme.ivy : Theme.ink3.opacity(0.5)).frame(width: 14, height: 14)
                    Text(connected ? "Connected" : "Set it up on iPhone").font(.system(size: 24, weight: .medium))
                        .foregroundStyle(connected ? Theme.ink : Theme.ink3)
                }
            }
            .padding(.horizontal, 34).padding(.vertical, 28)
            .frame(maxWidth: .infinity)
            .background(Color.white.opacity(0.07))
        }
        .buttonStyle(LitCardStyle(radius: 22, lift: 1.02))
    }
}
