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
                    Text("Settings").font(.system(size: 32, weight: .bold)).tracking(-0.5).padding(.top, 8)
                    HStack(spacing: 14) {
                        GrapeMark(color: .white).padding(11).frame(width: 52, height: 52).background(Theme.grape, in: Circle())
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Dionysus").font(.brand)
                            HStack(spacing: 6) {
                                if trakt.isAuthenticated { FormatBadge(text: "Trakt", solid: true) }
                                if !settings.realDebridApiKey.isEmpty { FormatBadge(text: "Real-Debrid", solid: true) }
                            }
                        }
                        Spacer()
                    }
                    .padding(16).background(Theme.tile, in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.hair))
                    group("Accounts", "person.crop.circle.fill") {
                        row("Real-Debrid") { if settings.realDebridApiKey.isEmpty { Image(systemName: "circle.dashed").foregroundStyle(Theme.ink3) } else { DoneDot() } }
                        Divider().overlay(Theme.hair)
                        if trakt.isAuthenticated {
                            Button(role: .destructive) { trakt.signOut() } label: { row("Trakt") { DoneDot() } }.buttonStyle(.plain)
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
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink2).labelStyle(.titleAndIcon)
            VStack(spacing: 0) { c() }.padding(.horizontal, 14).background(Theme.tile, in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.hair))
        }
    }
    private func row<T: View>(_ title: String, @ViewBuilder trailing: () -> T) -> some View {
        HStack { Text(title).font(.system(size: 16)); Spacer(); trailing() }.frame(height: 52).contentShape(Rectangle())
    }
}
