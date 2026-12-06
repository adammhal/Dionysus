import SwiftUI
import UIKit
import AVKit

struct TorrentFileInspectionView: View {
    let info: RealDebridTorrentInfo
    let previewStatus: LibraryViewModel.PreviewStatus
    let previewPlayer: AVPlayer?
    let embeddedSubtitles: [String]
    let chapterNames: [String]?
    let previewErrorMessage: String?
    let onConfirm: () -> Void
    let onCancel: () -> Void
    let onLoadPreview: () -> Void

    private var subtitleFiles: [RealDebridFile] { info.files.filter { $0.isSubtitle } }
    private var otherFiles: [RealDebridFile] { info.files.filter { !$0.isSubtitle } }
    private var isRarPackaged: Bool { info.files.contains { $0.isRarRelated } }
    private var isSeasonPack: Bool {
        info.files.filter { !$0.isSubtitle && !$0.isRarRelated && $0.bytes > 0 }.count > 1
    }
    private var detectedLanguages: [String] {
        Array(Set(subtitleFiles.compactMap { $0.subtitleLanguage })).sorted()
    }

    var body: some View {
        NavigationStack {
            List {
                if isRarPackaged {
                    Section {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "archivebox.fill")
                                .foregroundColor(.orange)
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("RAR Archive Detected")
                                    .font(.custom("Eurostile-Regular", size: 14))
                                    .foregroundColor(.orange)
                                Text("This torrent is packaged as a RAR archive. Infuse cannot open RAR files - preview and playback will not work.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section(isSeasonPack ? "Info" : "Preview") {
                    switch previewStatus {
                    case .idle:
                        Button {
                            onLoadPreview()
                        } label: {
                            Label(
                                isSeasonPack ? "Load Info (Episode 1)" : "Load Preview & Info",
                                systemImage: isSeasonPack ? "info.circle.fill" : "play.circle.fill"
                            )
                            .font(.custom("Eurostile-Regular", size: 16))
                        }
                    case .loading:
                        HStack(spacing: 12) {
                            ProgressView().scaleEffect(0.85)
                            Text(isSeasonPack
                                 ? "Checking episode 1 metadata..."
                                 : "Preparing preview — this may take a moment...")
                                .font(.custom("Eurostile-Regular", size: 14))
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 4)
                    case .ready:
                        if isSeasonPack {
                            Label("Metadata checked — Episode 1", systemImage: "checkmark.circle.fill")
                                .foregroundColor(.green)
                                .font(.custom("Eurostile-Regular", size: 14))
                        } else if let player = previewPlayer {
                            AZVideoPlayer(
                                player: player,
                                willBeginFullScreenPresentationWithAnimationCoordinator: { _, _ in
                                    OrientationManager.shared.mask = .all
                                },
                                willEndFullScreenPresentationWithAnimationCoordinator: { _, coordinator in
                                    OrientationManager.shared.mask = .portrait
                                    coordinator.animate(alongsideTransition: nil) { _ in
                                        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
                                            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
                                        }
                                    }
                                },
                                entersFullScreenWhenPlaybackBegins: true,
                                pausesWhenFullScreenPlaybackEnds: false
                            )
                            .frame(height: 200)
                            .cornerRadius(10)
                            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                        }
                    case .failed:
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Preview unavailable", systemImage: "exclamationmark.triangle")
                                .font(.custom("Eurostile-Regular", size: 13))
                                .foregroundColor(.orange)
                            Text(previewErrorMessage ?? (isRarPackaged
                                ? "Content is inside a RAR archive — Infuse cannot open RAR files."
                                : "Could not load preview."))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                if let names = chapterNames {
                    Section("Chapters") {
                        if names.isEmpty {
                            Label("No chapter markers", systemImage: "list.bullet.below.rectangle")
                                .foregroundColor(.secondary)
                                .font(.custom("Eurostile-Regular", size: 14))
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("\(names.count) chapter markers", systemImage: "list.bullet.below.rectangle")
                                    .foregroundColor(.green)
                                    .font(.custom("Eurostile-Regular", size: 14))
                                Text(names.prefix(5).joined(separator: " • ") + (names.count > 5 ? " ..." : ""))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section {
                    let hasExternal = !subtitleFiles.isEmpty
                    let hasEmbedded = !embeddedSubtitles.isEmpty
                    if !hasExternal && !hasEmbedded {
                        Label("No subtitles found in this torrent", systemImage: "captions.bubble")
                            .foregroundColor(.secondary)
                    } else {
                        if hasExternal {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("External subtitle files", systemImage: "captions.bubble.fill")
                                    .foregroundColor(.green)
                                Text(detectedLanguages.isEmpty
                                     ? "\(subtitleFiles.count) file(s) — language unknown"
                                     : detectedLanguages.joined(separator: " • "))
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                        if hasEmbedded {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Embedded subtitle tracks", systemImage: "captions.bubble.fill")
                                    .foregroundColor(.green)
                                Text(embeddedSubtitles.joined(separator: " • "))
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("Subtitles")
                }

                if !subtitleFiles.isEmpty {
                    Section("Subtitle Files") {
                        ForEach(subtitleFiles) { file in
                            HStack(spacing: 10) {
                                Image(systemName: "captions.bubble.fill")
                                    .foregroundColor(.green)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(URL(fileURLWithPath: file.path).lastPathComponent)
                                        .font(.custom("Eurostile-Regular", size: 13))
                                    if let lang = file.subtitleLanguage {
                                        Text(lang)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("Video & Other Files") {
                    ForEach(otherFiles) { file in
                        HStack(spacing: 10) {
                            Image(systemName: fileIcon(for: file))
                                .foregroundColor(fileIconColor(for: file))
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(URL(fileURLWithPath: file.path).lastPathComponent)
                                    .font(.custom("Eurostile-Regular", size: 13))
                                    .lineLimit(2)
                                Text(formatBytes(file.bytes))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle(info.filename)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onCancel() }
                        .foregroundColor(.red)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add to Library") { onConfirm() }
                        .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onDisappear { previewPlayer?.pause() }
    }

    private func fileIcon(for file: RealDebridFile) -> String {
        let lower = file.path.lowercased()
        if lower.hasSuffix(".mkv") || lower.hasSuffix(".mp4") || lower.hasSuffix(".avi") { return "film.fill" }
        if lower.hasSuffix(".rar") || lower.hasSuffix(".sfv") { return "archivebox.fill" }
        if lower.hasSuffix(".nfo") { return "info.circle.fill" }
        return "doc.fill"
    }

    private func fileIconColor(for file: RealDebridFile) -> Color {
        let lower = file.path.lowercased()
        if lower.hasSuffix(".mkv") || lower.hasSuffix(".mp4") || lower.hasSuffix(".avi") { return .blue }
        if lower.hasSuffix(".rar") || lower.hasSuffix(".sfv") { return .orange }
        return .secondary
    }

    private func formatBytes(_ bytes: Int) -> String {
        let gb = Double(bytes) / 1_073_741_824
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        let mb = Double(bytes) / 1_048_576
        if mb >= 1 { return String(format: "%.2f MB", mb) }
        return "\(bytes) B"
    }
}

// MARK: - AZVideoPlayer (adapted from github.com/adamzarn/AZVideoPlayer)
