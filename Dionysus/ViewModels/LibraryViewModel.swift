import SwiftUI
import UIKit
import AVKit

@MainActor
class LibraryViewModel: ObservableObject {
    @Published var torrents: [Torrent] = []
    @Published var isLoading = false
    @Published var isWakingServer = false
    @Published var errorMessage: String?
    @Published var addState: LoadingState = .idle
    @Published var existingTorrentHashes: Set<String> = []
    /// Set when Real-Debrid refuses (for example a bad key); sources still show.
    @Published var rdProblem: String?
    @Published var pendingTorrentId: String? = nil {
        didSet {
            if let id = pendingTorrentId {
                UserDefaults.standard.set(id, forKey: "orphanedPendingTorrentId")
            } else {
                UserDefaults.standard.removeObject(forKey: "orphanedPendingTorrentId")
            }
        }
    }
    @Published var pendingTorrentInfo: RealDebridTorrentInfo? = nil
    private var hasSelectedFiles = false

    enum PreviewStatus { case idle, loading, ready, failed }
    @Published var previewStatus: PreviewStatus = .idle
    @Published var previewPlayer: AVPlayer? = nil
    @Published var previewSubtitles: [String] = []
    @Published var chapterNames: [String]? = nil
    @Published var previewErrorMessage: String? = nil
    @Published var addErrorMessage: String? = nil
    /// Why the last add failed, for the Sources row.
    @Published var addProblem: Problem? = nil
    /// The last add failed because Real-Debrid blocks this release (copyright claim).
    @Published var addBlocked = false

    init() {
        // Clean up any torrent left pending from a previous session (e.g. force-kill)
        if let orphanId = UserDefaults.standard.string(forKey: "orphanedPendingTorrentId") {
            UserDefaults.standard.removeObject(forKey: "orphanedPendingTorrentId")
            Task { try? await APIService.shared.deleteTorrent(id: orphanId) }
        }
    }

    func fetchTorrents(for query: String, imdbId: String? = nil, tmdbId: Int? = nil, forceRefresh: Bool = false) async {
        isLoading = true
        isWakingServer = false
        errorMessage = nil

        let retryDelays: [UInt64] = [2_000_000_000, 4_000_000_000, 8_000_000_000]
        var lastError: Error?

        for attempt in 0..<(retryDelays.count + 1) {
            if attempt > 0 {
                isWakingServer = true
                try? await Task.sleep(nanoseconds: retryDelays[attempt - 1])
            }
            do {
                // Sources do not depend on Real-Debrid: a bad RD key must not hide every result.
                let fetchedTorrents = try await APIService.shared.searchTorrents(query: query, imdbId: imdbId, tmdbId: tmdbId, forceRefresh: forceRefresh)
                self.torrents = fetchedTorrents
                isWakingServer = false
                isLoading = false
                HapticManager.shared.success()
                do {
                    self.existingTorrentHashes = try await APIService.shared.fetchUserTorrentHashes()
                    self.rdProblem = nil
                } catch let e as APIError {
                    self.rdProblem = e.localizedDescription
                } catch { self.rdProblem = error.localizedDescription }
                return
            } catch {
                lastError = error
            }
        }

        isWakingServer = false
        if let apiError = lastError as? APIError {
            self.errorMessage = apiError.localizedDescription
        } else if let error = lastError {
            self.errorMessage = "Failed to fetch sources: \(error.localizedDescription)"
        } else {
            self.errorMessage = "Failed to fetch sources."
        }
        isLoading = false
    }

    func startAddTorrent(magnet: String) async {
        addState = .loading
        addErrorMessage = nil
        addProblem = nil
        addBlocked = false
        do {
            let (id, info) = try await APIService.shared.addMagnetForInspection(magnet: magnet)
            pendingTorrentId = id
            pendingTorrentInfo = info
            addState = .idle
        } catch let error as APIError {
            addState = .error
            addErrorMessage = friendlyMessage(for: error, context: .addMagnet)
            addProblem = Problem(error)
            addBlocked = SmartPicker.isBlocked(error)
        } catch {
            addState = .error
            addErrorMessage = error.localizedDescription
            addProblem = Problem(error)
        }
    }

    func loadPreviewURL() async -> (url: URL?, embeddedSubtitles: [String]) {
        guard let id = pendingTorrentId, let info = pendingTorrentInfo else { return (nil, []) }
        do {
            if !hasSelectedFiles {
                try await APIService.shared.confirmTorrentSelection(id: id)
                hasSelectedFiles = true
            }
            let downloaded = try await APIService.shared.pollUntilDownloaded(id: id)
            // links[] maps 1:1 to selected files only — filter to selected before indexing
            let selectedFiles = downloaded.files.filter { $0.selected == 1 }
            print("[Preview] \(selectedFiles.count) selected files, \(downloaded.links.count) links")
            // When RD packages files into a single archive, links.count won't match selectedFiles.count.
            // In that case there's no per-file index we can trust, so just use links[0].
            let link: String
            if selectedFiles.count == downloaded.links.count {
                let videoFiles = selectedFiles.enumerated()
                    .filter { !$0.element.isSubtitle && $0.element.bytes > 0 }
                // Always pick the first video file by index (episode 1 for season packs,
                // only file for movies) so metadata is consistent and reproducible.
                let videoIndex = videoFiles.min(by: { $0.offset < $1.offset })?.offset ?? 0
                link = downloaded.links[videoIndex]
            } else {
                link = downloaded.links[0]
            }
            let unrestricted = try await APIService.shared.unrestrict(link: link)
            guard unrestricted.isPlayable else {
                print("[Preview] Not a video (\(unrestricted.mimeType)) — preview unavailable")
                previewErrorMessage = "File isn't a playable video format (\(unrestricted.mimeType))."
                return (nil, [])
            }
            // RD download IDs are always 13 base chars + a 3-digit server-routing suffix
            let baseId = String(unrestricted.id.prefix(13))
            // Fetch media info — contains modelUrl for subtitle-aware HLS and subtitle track list
            let mediaInfo = try? await APIService.shared.fetchMediaInfos(id: baseId)
            let subtitles = mediaInfo?.subtitleLanguages ?? []
            guard unrestricted.streamable == 1 else {
                print("[Preview] Not streamable — preview unavailable")
                previewErrorMessage = "Real-Debrid can't stream this file — it may need transcoding."
                return (nil, subtitles)
            }
            let playURL: URL?
            if let modelUrl = mediaInfo?.modelUrl,
               let engKey = mediaInfo?.subtitleTrackKeys.first(where: { $0.hasPrefix("eng") }) {
                let hlsString = modelUrl
                    .replacingOccurrences(of: "{audio}", with: "eng1")
                    .replacingOccurrences(of: "{subtitles}", with: engKey)
                    .replacingOccurrences(of: "{audioCodec}", with: "aac")
                    .replacingOccurrences(of: "{quality}", with: "full")
                    .replacingOccurrences(of: "{format}", with: "m3u8")
                print("[Preview] Subtitle-aware HLS: \(hlsString)")
                playURL = URL(string: hlsString)
            } else if let streamURL = try? await APIService.shared.fetchStreamURL(id: baseId) {
                playURL = streamURL
            } else {
                print("[Preview] Transcode unavailable — preview unavailable")
                previewErrorMessage = "Streaming unavailable for this file."
                playURL = nil
            }
            return (playURL, subtitles)
        } catch let error as APIError {
            print("[Preview] Error: \(error)")
            previewErrorMessage = friendlyMessage(for: error, context: .preview)
            return (nil, [])
        } catch {
            print("[Preview] Error: \(error)")
            previewErrorMessage = error.localizedDescription
            return (nil, [])
        }
    }

    func loadPreview() async {
        previewStatus = .loading
        previewErrorMessage = nil
        chapterNames = nil
        let result = await loadPreviewURL()
        previewSubtitles = result.embeddedSubtitles
        if let url = result.url {
            previewPlayer = AVPlayer(url: url)
            previewStatus = .ready
            chapterNames = await loadChapterNames(from: url)
        } else {
            previewStatus = .failed
        }
    }

    private func loadChapterNames(from url: URL) async -> [String] {
        let asset = AVURLAsset(url: url)
        guard let locale = (try? await asset.load(.availableChapterLocales))?.first else { return [] }
        let groups = (try? await asset.loadChapterMetadataGroups(
            withTitleLocale: locale,
            containingItemsWithCommonKeys: [.commonKeyTitle]
        )) ?? []
        var names: [String] = []
        for group in groups {
            if let item = group.items.first(where: { $0.commonKey == .commonKeyTitle }),
               let title = try? await item.load(.stringValue) {
                names.append(title)
            }
        }
        return names
    }

    private enum ErrorContext { case addMagnet, preview }
    private func friendlyMessage(for error: APIError, context: ErrorContext) -> String {
        switch error {
        case .torrentFailed:
            return error.localizedDescription ?? "Torrent failed on Real-Debrid."
        case .serverError(_, 408):
            switch context {
            case .addMagnet:
                return "Timed out resolving the magnet link. The torrent may be invalid or unavailable."
            case .preview:
                return "Still downloading after 60 seconds — add it now and check back in Infuse."
            }
        case .unauthorized:
            return "Real-Debrid API key is invalid or expired. Update it in Settings."
        default:
            return error.localizedDescription ?? "An unknown error occurred."
        }
    }

    func confirmTorrent() async {
        guard let id = pendingTorrentId, let info = pendingTorrentInfo else { return }
        let alreadySelected = hasSelectedFiles
        pendingTorrentId = nil
        pendingTorrentInfo = nil
        hasSelectedFiles = false
        previewStatus = .idle
        previewPlayer = nil
        previewSubtitles = []
        previewErrorMessage = nil
        chapterNames = nil
        addState = .loading
        do {
            if !alreadySelected {
                try await APIService.shared.confirmTorrentSelection(id: id)
            }
            existingTorrentHashes.insert(info.hash.lowercased())
            addState = .success
            HapticManager.shared.success()
            // Silently add+delete a dummy entry to bump the RD library state,
            // so Infuse detects a change and rescans, picking up the real item.
            Task.detached { await APIService.shared.addDummyAndDelete() }
        } catch {
            addProblem = Problem(error)
            addState = .error
        }
    }

    func cancelPendingTorrent() async {
        guard let id = pendingTorrentId else { return }
        pendingTorrentId = nil
        pendingTorrentInfo = nil
        hasSelectedFiles = false
        previewStatus = .idle
        previewPlayer = nil
        previewSubtitles = []
        previewErrorMessage = nil
        chapterNames = nil
        try? await APIService.shared.deleteTorrent(id: id)
    }
}
