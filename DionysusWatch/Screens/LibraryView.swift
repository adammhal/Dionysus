import SwiftUI

/// What is on Real-Debrid, newest first. Swipe to delete; refresh at the top; downloads update by themselves.
struct LibraryView: View {
    @State private var store = LibraryStore.shared

    var body: some View {
        Group {
            if store.items.isEmpty && !store.loaded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.1)).frame(height: 46)
                    }
                }
                .padding(.horizontal, 6)
                .frame(maxHeight: .infinity, alignment: .top)
            } else if store.items.isEmpty {
                VStack(spacing: 8) {
                    if let problem = store.problem { ProblemCard(problem: problem, compact: true) }
                    else { Text("Nothing here yet").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink2) }
                }
            } else {
                List {
                    ForEach(store.items) { t in
                        LibraryRow(torrent: t)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) { store.delete(t) } label: { Image(systemName: "trash") }
                            }
                    }
                }
                .listStyle(.carousel)
            }
        }
        .navigationTitle("Library")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Haptic.tap(); Task { await store.refresh() } } label: {
                    Image(systemName: "arrow.clockwise").foregroundStyle(Theme.ink)
                        .symbolEffect(.rotate, isActive: store.refreshing)
                }
                .tint(Color.white.opacity(0.14))
                .accessibilityLabel("Refresh")
            }
        }
        .task {
            // the saved list shows at once; this only brings in what changed
            await store.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(store.busy ? 4 : 30))
                await store.refresh()
            }
        }
    }
}

/// The library, saved on the watch. Opens with the last list; refreshes merge in only what changed.
@MainActor @Observable
final class LibraryStore {
    static let shared = LibraryStore()
    private(set) var items: [RealDebridTorrent] = []
    private(set) var loaded = false
    private(set) var refreshing = false
    var problem: Problem?
    var busy: Bool { items.contains { $0.status != "downloaded" && !$0.isFailed } }

    private let file = URL.applicationSupportDirectory.appending(path: "library.json")

    init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([RealDebridTorrent].self, from: data) {
            items = saved; loaded = true
        }
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let fresh = try await APIService.shared.fetchTorrents(page: 1)
            loaded = true; problem = nil
            guard fresh.map(signature) != items.map(signature) else { return }
            withAnimation(Theme.standard) { items = fresh }
            save()
        } catch { problem = Problem(error); loaded = true }
    }

    func delete(_ t: RealDebridTorrent) {
        withAnimation(Theme.standard) { items.removeAll { $0.id == t.id } }
        save()
        Haptic.tap()
        Task {
            do { try await APIService.shared.deleteTorrent(id: t.id) }
            catch { problem = Problem(error); Haptic.fail(); await refresh() }
        }
    }

    private func signature(_ t: RealDebridTorrent) -> String { "\(t.id)|\(t.status)|\(Int(t.progress ?? 0))" }
    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: file, options: .atomic)
    }
}

private struct LibraryRow: View {
    let torrent: RealDebridTorrent
    var body: some View {
        HStack(spacing: 8) {
            mark
            VStack(alignment: .leading, spacing: 2) {
                Text(ReleaseName.readable(torrent.filename)).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Text(detail).font(.system(size: 11, weight: .medium)).foregroundStyle(torrent.isFailed ? Theme.danger : Theme.ink3).lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }
    private var detail: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(torrent.bytes), countStyle: .file)
        if torrent.status == "downloaded" { return size }
        if torrent.status == "downloading", let p = torrent.progress { return "\(Int(p))% · \(size)" }
        return torrent.statusLabel
    }
    @ViewBuilder private var mark: some View {
        if torrent.status == "downloaded" {
            DoneDot(size: 16)
        } else if torrent.isFailed {
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 16)).foregroundStyle(Theme.danger)
        } else {
            Circle().trim(from: 0, to: max(0.04, (torrent.progress ?? 0) / 100))
                .stroke(Theme.lamp, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .background(Circle().stroke(Color.white.opacity(0.16), lineWidth: 2.5))
                .frame(width: 16, height: 16)
        }
    }
}
