import Foundation

/// Titles gotten through Dionysus, kept on the phone so Home can show "Ready to watch" with artwork.
@MainActor
final class LocalLibrary: ObservableObject {
    static let shared = LocalLibrary()
    struct Entry: Codable, Identifiable, Hashable {
        var id: String { key }
        let key: String; let tmdbId: Int; let isShow: Bool; let title: String
        let posterPath: String?; let backdropPath: String?; let quality: String?; let added: Date
    }
    @Published private(set) var entries: [Entry] = []
    private let storeKey = "dionysus.localLibrary"

    init() {
        if let d = UserDefaults.standard.data(forKey: storeKey), let e = try? JSONDecoder().decode([Entry].self, from: d) { entries = e }
    }
    func add(_ item: MediaItem, quality: String?) {
        entries.removeAll { $0.key == item.key }
        entries.insert(Entry(key: item.key, tmdbId: item.id, isShow: item.isShow, title: item.title, posterPath: item.posterPath, backdropPath: item.backdropPath, quality: quality, added: .now), at: 0)
        save()
    }
    func remove(_ key: String) { entries.removeAll { $0.key == key }; save() }
    private func save() { if let d = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(d, forKey: storeKey) } }
}
