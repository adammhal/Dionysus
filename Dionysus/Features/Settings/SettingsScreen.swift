import SwiftUI
import AuthenticationServices

/// Settings, the way Apple TV and Trakt keep them: an account card, then plain rows. Icons only on the groups.
struct SettingsScreen: View {
    @StateObject private var settings = SettingsManager.shared
    @StateObject private var trakt = TraktService.shared
    @Environment(\.webAuthenticationSession) private var webAuth
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // the app icon under a lamp
                    VStack(spacing: 12) {
                        GrapeMark().padding(15).frame(width: 76, height: 76)
                            .background(Color(red: 10 / 255, green: 4 / 255, blue: 8 / 255), in: RoundedRectangle(cornerRadius: 18))
                            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(0.08)))
                            .shadow(color: .black.opacity(0.6), radius: 20, y: 12)
                        Text("DIONYSUS").font(.system(size: 13, weight: .semibold)).tracking(4.2).foregroundStyle(Theme.ink2)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 16)
                    .background { StagePool().frame(width: 300, height: 180).offset(y: -30) }
                    group("Accounts", "person.crop.circle.fill") {
                        row("Real-Debrid") { if settings.realDebridApiKey.isEmpty { Image(systemName: "circle.dashed").foregroundStyle(Theme.ink3) } else { LampDot() } }
                        Divider().overlay(Theme.hair)
                        if trakt.isAuthenticated {
                            Button(role: .destructive) { trakt.signOut() } label: { row("Trakt") { LampDot() } }.buttonStyle(.plain)
                        } else {
                            Button {
                                Task {
                                    if let url = try? await webAuth.authenticate(using: trakt.makeAuthorizationURL(), callbackURLScheme: "dionysus", preferredBrowserSession: .shared) {
                                        trakt.handle(url: url)
                                    }
                                }
                            } label: { row("Trakt") { if trakt.isAuthenticating { ProgressView() } else { Image(systemName: "arrow.up.right").foregroundStyle(Theme.ink2) } } }
                            .buttonStyle(.plain)
                        }
                    }
                    group("Keys", "key.fill") {
                        KeyRow(title: "TMDB", key: $settings.tmdbApiKey)
                        Divider().overlay(Theme.hair)
                        KeyRow(title: "Real-Debrid", key: $settings.realDebridApiKey)
                    }
                    group("Library", "rectangle.stack.fill") {
                        NavigationLink { HealthCheckScreen() } label: { row("Health check") { Image(systemName: "chevron.right").foregroundStyle(Theme.ink3) } }.buttonStyle(.plain)
                    }
                    group("About", "info.circle.fill") { row("Version") { FormatBadge(text: "0.1.0 Beta") } }
                }
                .frame(maxWidth: 720)
                .padding(.horizontal, 20).padding(.bottom, 120)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(Theme.page)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func group<C: View>(_ title: String, _ icon: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(title.uppercased()).tracking(1) } icon: { Image(systemName: icon).foregroundStyle(Theme.lamp) }.font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink3)
            VStack(spacing: 0) { c() }.padding(.horizontal, 14).background(Theme.tile, in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.hair))
        }
    }
    private func row<T: View>(_ title: String, @ViewBuilder trailing: () -> T) -> some View {
        HStack { Text(title).font(.system(size: 16)); Spacer(); trailing() }.frame(height: 52).contentShape(Rectangle())
    }
}
