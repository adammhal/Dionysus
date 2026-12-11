import Foundation

class SettingsManager: ObservableObject {
    static let shared = SettingsManager()

    @Published var tmdbApiKey: String {
        didSet {
            UserDefaults.standard.set(tmdbApiKey, forKey: "tmdbApiKey")
            #if os(iOS)
            KeySync.shared.push()
            #endif
        }
    }

    @Published var realDebridApiKey: String {
        didSet {
            UserDefaults.standard.set(realDebridApiKey, forKey: "realDebridApiKey")
            #if os(iOS)
            KeySync.shared.push()
            #endif
        }
    }

    private init() {
        self.tmdbApiKey = UserDefaults.standard.string(forKey: "tmdbApiKey") ?? Secrets.tmdbApiKey
        self.realDebridApiKey = UserDefaults.standard.string(forKey: "realDebridApiKey") ?? Secrets.realDebridApiKey
    }
}
