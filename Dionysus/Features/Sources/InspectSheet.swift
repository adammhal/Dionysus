import SwiftUI
import AVKit

/// Look inside a source before getting it: a preview, the files, the subtitle languages, then Get or drop it.
struct InspectSheet: View {
    let info: RealDebridTorrentInfo
    let quality: String?
    @ObservedObject var vm: LibraryViewModel
    let onGet: () -> Void
    let onCancel: () -> Void

    private var videos: [RealDebridFile] { info.files.filter { !$0.isSubtitle && !$0.isRarRelated && $0.bytes > 0 }.sorted { $0.bytes > $1.bytes } }
    /// External subtitle files plus the tracks inside the video (read once the preview loads).
    private var languages: [String] { Array(Set(info.files.compactMap { $0.isSubtitle ? $0.subtitleLanguage : nil } + vm.previewSubtitles)).sorted() }
    private func size(_ b: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 10) {
                        ResolutionBadge(quality: quality)
                        FormatMarks(name: info.filename)
                        Spacer()
                        FormatBadge(text: size(info.bytes), solid: true)
                        if videos.count > 1 { FormatBadge(text: "\(videos.count) files") }
                    }
                    Text(info.filename).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink2).lineLimit(3)
                    preview
                    if !videos.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(videos.prefix(30)) { f in
                                HStack(spacing: 12) {
                                    Image(systemName: "film.fill").font(.system(size: 13)).foregroundStyle(Theme.ink3).frame(width: 22)
                                    Text((f.path as NSString).lastPathComponent).font(.system(size: 13)).lineLimit(1)
                                    Spacer()
                                    Text(size(f.bytes)).font(.system(size: 13)).foregroundStyle(Theme.ink2).monospacedDigit()
                                }
                                .frame(height: 46)
                                if f.id != videos.prefix(30).last?.id { Divider().overlay(Theme.hair) }
                            }
                        }
                        .padding(.horizontal, 14).background(Theme.tile, in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.hair))
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Subtitles", systemImage: "captions.bubble.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink2)
                        if !languages.isEmpty {
                            FlowRow(spacing: 6) { ForEach(languages, id: \.self) { FormatBadge(text: $0.uppercased(), solid: $0.lowercased().hasPrefix("en")) } }
                        } else if vm.previewStatus == .loading {
                            ProgressView().controlSize(.small).tint(Theme.wine)
                        } else {
                            Image(systemName: "captions.bubble").font(.system(size: 15)).foregroundStyle(Theme.ink3).overlay(Rectangle().fill(Theme.ink3).frame(width: 22, height: 1.5).rotationEffect(.degrees(-35)))
                        }
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.tile, in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.hair))
                }
                .padding(20)
            }
            HStack(spacing: 12) {
                Button(action: onCancel) { GlassCircle(systemName: "xmark") }.buttonStyle(.plain)
                Button(action: onGet) { HStack(spacing: 7) { Image(systemName: "plus"); Text("Get") }.frame(maxWidth: .infinity) }.buttonStyle(PrimaryCapsuleStyle())
            }
            .padding(.horizontal, 20).padding(.bottom, 12)
        }
        .background(Theme.raised)
        .presentationDetents([.large])
        .presentationCornerRadius(26)
        .presentationBackground(Theme.raised)
        .task { if vm.previewStatus == .idle { await vm.loadPreview() } }
    }

    @ViewBuilder private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 15).fill(Color.black)
            switch vm.previewStatus {
            case .idle:
                Button { Task { await vm.loadPreview() } } label: { GlassCircle(systemName: "play.fill", size: 64) }.buttonStyle(.plain)
            case .loading:
                ProgressView().controlSize(.large).tint(Theme.wine)
            case .ready:
                if let p = vm.previewPlayer { VideoPlayer(player: p).onAppear { p.play() } }
            case .failed:
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 22)).foregroundStyle(Theme.danger)
                    if let m = vm.previewErrorMessage { Text(m).font(.system(size: 13)).foregroundStyle(Theme.ink2).multilineTextAlignment(.center).padding(.horizontal, 20) }
                }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .animation(Theme.standard, value: vm.previewStatus)
        .sensoryFeedback(.success, trigger: vm.previewStatus == .ready)
    }
}
