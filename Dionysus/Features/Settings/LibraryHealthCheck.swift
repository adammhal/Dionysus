import Foundation
import SwiftUI

// MARK: - Models

struct TorrentHealthResult: Identifiable {
    let id: String
    let torrentName: String
    let flaggedFiles: [FlaggedFile]

    struct FlaggedFile: Identifiable {
        let id = UUID()
        let filename: String
        let reason: Reason
        enum Reason { case infringing, unreachable }
    }
}

// MARK: - ViewModel

@MainActor
class LibraryHealthCheckViewModel: ObservableObject {
    enum State {
        case idle
        case fetchingList
        case checking(checked: Int, total: Int)
        case done(checked: Int)
        case failed(String)
    }

    @Published var state: State = .idle
    @Published var results: [TorrentHealthResult] = []

    private var checkTask: Task<Void, Never>?

    func start() {
        checkTask = Task { await run() }
    }

    func cancel() {
        checkTask?.cancel()
        checkTask = nil
        state = .idle
        results = []
    }

    private func run() async {
        state = .fetchingList
        results = []

        do {
            // Collect all downloaded torrents
            var allTorrents: [RealDebridTorrent] = []
            var page = 1
            while true {
                try Task.checkCancellation()
                let batch = try await APIService.shared.fetchTorrents(page: page)
                if batch.isEmpty { break }
                allTorrents.append(contentsOf: batch)
                page += 1
            }

            let toCheck = allTorrents.filter { $0.status == "downloaded" }
            state = .checking(checked: 0, total: toCheck.count)

            // Process in batches of 5 to stay well under the 250 req/min limit
            let batchSize = 5
            var checked = 0

            for batchStart in stride(from: 0, to: toCheck.count, by: batchSize) {
                try Task.checkCancellation()
                let slice = toCheck[batchStart..<min(batchStart + batchSize, toCheck.count)]

                await withTaskGroup(of: TorrentHealthResult?.self) { group in
                    for torrent in slice {
                        group.addTask { await self.checkTorrent(torrent) }
                    }
                    for await result in group {
                        checked += 1
                        state = .checking(checked: checked, total: toCheck.count)
                        if let result, !result.flaggedFiles.isEmpty {
                            results.append(result)
                        }
                    }
                }

                // 300ms pause between batches
                if batchStart + batchSize < toCheck.count {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }

            state = .done(checked: checked)
        } catch is CancellationError {
            // user cancelled — state already reset in cancel()
        } catch let error as APIError {
            state = .failed(error.localizedDescription ?? "Check failed.")
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func checkTorrent(_ torrent: RealDebridTorrent) async -> TorrentHealthResult? {
        guard let info = try? await APIService.shared.fetchTorrentInfo(id: torrent.id) else {
            return nil
        }
        let selectedFiles = info.files.filter { $0.selected == 1 }
        guard selectedFiles.count == info.links.count, !info.links.isEmpty else { return nil }

        var flagged: [TorrentHealthResult.FlaggedFile] = []

        await withTaskGroup(of: TorrentHealthResult.FlaggedFile?.self) { group in
            for (index, file) in selectedFiles.enumerated() {
                let link = info.links[index]
                let filename = URL(fileURLWithPath: file.path).lastPathComponent
                group.addTask {
                    do {
                        _ = try await APIService.shared.unrestrict(link: link)
                        return nil
                    } catch APIError.infringingFile {
                        return TorrentHealthResult.FlaggedFile(filename: filename, reason: .infringing)
                    } catch {
                        return TorrentHealthResult.FlaggedFile(filename: filename, reason: .unreachable)
                    }
                }
            }
            for await entry in group {
                if let entry { flagged.append(entry) }
            }
        }

        guard !flagged.isEmpty else { return nil }
        return TorrentHealthResult(id: torrent.id, torrentName: torrent.filename, flaggedFiles: flagged)
    }
}
