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
                .onOpenURL { TraktService.shared.handle(url: $0) }
        }
    }
}
