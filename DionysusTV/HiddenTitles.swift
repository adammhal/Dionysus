import Foundation

/// Titles Adam hid from Home (spec v1.6). Keyed by MediaItem.key, kept in UserDefaults, restored from Settings.
@MainActor
final class HiddenTitles: ObservableObject {
    static let shared = HiddenTitles()

    struct Entry: Codable, Identifiable, Hashable {
        let key: String
        let title: String
        var id: String { key }
    }

    @Published private(set) var entries: [Entry] = []
    private let defaultsKey = "dionysus.hiddenTitles"

    var keys: Set<String> { Set(entries.map(\.key)) }

    private init() { load() }

    func hide(_ item: MediaItem) {
        guard !keys.contains(item.key) else { return }
        entries.append(Entry(key: item.key, title: item.title))
        save()
    }

    func restore(_ entry: Entry) {
        entries.removeAll { $0.key == entry.key }
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        entries = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: defaultsKey) }
    }
}
