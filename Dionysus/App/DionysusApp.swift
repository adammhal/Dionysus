import SwiftUI

@main
struct DionysusApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .preferredColorScheme(.dark)
                .task { await APIService.shared.pingServer() }
                .onOpenURL { url in
                    // The Live Activity opens dionysus://library?item=...; everything else is the Trakt callback.
                    if url.host == "library" { state.homePath = NavigationPath(); state.tab = .library; return }
                    TraktService.shared.handle(url: url)
                }
        }
    }
}
