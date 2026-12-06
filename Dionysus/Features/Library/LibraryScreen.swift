import SwiftUI

/// Real-Debrid files. Filter, swipe left to delete, tap for the file and its health check.
struct LibraryScreen: View {
    @EnvironmentObject var state: AppState
    @StateObject private var vm = DebridFilesViewModel()
    @StateObject private var local = LocalLibrary.shared
    @State private var tick = 0
    @State private var selected: RealDebridTorrent?

    var body: some View {
        NavigationStack(path: $state.libraryPath) {
            List {
                Section {
                    HStack {
                        Text("Library").font(.system(size: 32, weight: .bold)).tracking(-0.5)
                        Spacer()
                        Text("\(vm.torrents.count)").font(.system(size: 15, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                            .padding(.horizontal, 11).frame(minHeight: 30).background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .listRowBackground(Color.clear).listRowSeparator(.hidden).padding(.top, 8)
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.ink3)
                        TextField("Filter", text: $vm.searchText).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    .padding(.horizontal, 12).frame(height: 40).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
                if vm.isLoading && vm.torrents.isEmpty {
                    ForEach(0..<6, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)).frame(height: 63).listRowBackground(Color.clear).listRowSeparator(.hidden)
                    }
                }
                ForEach(vm.torrents) { t in
                    Button { selected = t } label: { LibraryRow(torrent: t) }.buttonStyle(.plain)
                        .listRowBackground(Theme.page).listRowSeparatorTint(Theme.hair)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { Task { await vm.deleteTorrent(id: t.id) } } label: { Image(systemName: "trash.fill") }
                        }
                        .onAppear { tick += 1 }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.page)
            .contentMargins(.bottom, 110, for: .scrollContent)
            .foldsChrome(state)
            .refreshable { await vm.loadAllTorrents(forceRefresh: true) }
            .sensoryFeedback(.impact(weight: .light, intensity: 0.5), trigger: tick)
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(item: $selected) { t in LibraryFileSheet(torrent: t) { Task { await vm.deleteTorrent(id: t.id) }; selected = nil } }
        // shows the cached list at once, then refreshes it every time you come to Library
        .task { await vm.loadAllTorrents(forceRefresh: !vm.torrents.isEmpty) }
        .onChange(of: state.tab) { _, t in if t == .library { Task { await vm.loadAllTorrents(forceRefresh: true) } } }
        .onChange(of: state.libraryPulse) { _, _ in Task { await vm.loadAllTorrents(forceRefresh: true) } }
    }
}

struct LibraryRow: View {
    let torrent: RealDebridTorrent
    @State private var match: MediaItem?
    private var quality: String? {
        let n = torrent.filename.lowercased()
        return n.contains("2160p") ? "2160p" : n.contains("1080p") ? "1080p" : n.contains("720p") ? "720p" : nil
    }
    private var downloading: Bool { torrent.status == "downloading" || torrent.status == "queued" || torrent.status == "magnet_conversion" }
    var body: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                ArtFill(url: tmdbURL(match?.backdropPath, "w300"), height: 63).frame(width: 112).clipShape(RoundedRectangle(cornerRadius: 8))
                if torrent.status == "downloaded" { DoneDot(size: 20).padding(5) }
                else if torrent.isFailed { Image(systemName: "xmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white).frame(width: 20, height: 20).background(Theme.danger, in: Circle()).padding(5) }
                else if downloading { ProgressRing(progress: (torrent.progress ?? 0) / 100).frame(width: 22, height: 22).padding(5) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(match?.title ?? TitleMatcher.parse(torrent.filename).title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                HStack(spacing: 5) {
                    if quality != nil { ResolutionBadge(quality: quality).scaleEffect(0.78, anchor: .leading).frame(width: 40, alignment: .leading) }
                    FormatMarks(name: torrent.filename)
                    if downloading, let s = torrent.seeders { HStack(spacing: 3) { Image(systemName: "arrow.up.arrow.down").font(.system(size: 9, weight: .bold)); Text("\(s)") }.font(.system(size: 12)).foregroundStyle(Theme.ink2) }
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: Int64(torrent.bytes), countStyle: .file)).font(.system(size: 13)).foregroundStyle(Theme.ink2).monospacedDigit()
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .task(id: torrent.id) { match = await TitleMatcher.shared.match(torrent.filename) }
    }
}

struct ProgressRing: View {
    let progress: Double
    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.6))
            Circle().trim(from: 0, to: max(0.03, progress)).stroke(Theme.wine, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)).padding(2)
        }
    }
}

/// One Real-Debrid file: its poster, state, progress, the files inside, a health check, delete.
struct LibraryFileSheet: View {
    let torrent: RealDebridTorrent
    let onDelete: () -> Void
    @StateObject private var vm = FileDetailsViewModel()
    @State private var match: MediaItem?
    @State private var confirmDelete = false
    private func size(_ b: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ZStack(alignment: .bottomLeading) {
                    ArtFill(url: tmdbURL(match?.backdropPath, "w780"), height: 200)
                    LinearGradient(colors: [.clear, Theme.raised], startPoint: .center, endPoint: .bottom) // ui-taste: art-scrim
                    if let match { LogoImage(item: match, maxWidth: 220, maxHeight: 70, alignment: .leading).padding(16) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 15))
                HStack(spacing: 8) {
                    ResolutionBadge(quality: torrent.filename.contains("2160p") ? "2160p" : torrent.filename.contains("1080p") ? "1080p" : torrent.filename.contains("720p") ? "720p" : nil)
                    FormatMarks(name: torrent.filename)
                    Spacer()
                    FormatBadge(text: size(torrent.bytes), solid: true)
                    if torrent.status == "downloaded" { DoneDot() }
                }
                Text(torrent.filename).font(.system(size: 13)).foregroundStyle(Theme.ink3).lineLimit(3)
                if torrent.status != "downloaded" {
                    VStack(alignment: .leading, spacing: 8) {
                        GeometryReader { g in Capsule().fill(Color.white.opacity(0.08)).overlay(alignment: .leading) { Capsule().fill(Theme.wine).frame(width: g.size.width * (torrent.progress ?? 0) / 100) } }.frame(height: 6)
                        HStack(spacing: 14) {
                            Text("\(Int(torrent.progress ?? 0))%").monospacedDigit()
                            if let s = torrent.seeders { Label("\(s)", systemImage: "arrow.up.arrow.down") }
                            if let sp = torrent.speed, sp > 0 { Label(ByteCountFormatter.string(fromByteCount: Int64(sp), countStyle: .file) + "/s", systemImage: "arrow.down") }
                        }
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink2)
                    }
                }
                if let info = vm.torrentInfo {
                    VStack(spacing: 0) {
                        ForEach(Array(info.files.filter { $0.selected == 1 }.enumerated()), id: \.element.id) { i, f in
                            HStack(spacing: 12) {
                                Image(systemName: f.isSubtitle ? "captions.bubble.fill" : "film.fill").font(.system(size: 13)).foregroundStyle(Theme.ink3).frame(width: 22)
                                Text((f.path as NSString).lastPathComponent).font(.system(size: 13)).lineLimit(1)
                                Spacer()
                                switch vm.fileHealth[i] {
                                case .ok?: DoneDot(size: 18)
                                case .infringing?, .failed?: Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white).frame(width: 18, height: 18).background(Theme.danger, in: Circle())
                                case .checking?: ProgressView().controlSize(.mini)
                                case nil: Text(size(f.bytes)).font(.system(size: 13)).foregroundStyle(Theme.ink2)
                                }
                            }
                            .frame(height: 44)
                        }
                    }
                    .padding(.horizontal, 14).background(Theme.tile, in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.hair))
                } else if vm.isLoading { ProgressView().tint(Theme.wine).frame(maxWidth: .infinity) }
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash.fill").frame(maxWidth: .infinity).frame(height: 46) }
                    .foregroundStyle(Theme.danger).background(Theme.danger.opacity(0.12), in: Capsule())
                    .confirmationDialog("Delete from Real-Debrid?", isPresented: $confirmDelete) { Button("Delete", role: .destructive, action: onDelete) }
            }
            .padding(20)
        }
        .background(Theme.raised)
        .presentationDetents([.medium, .large])
        .presentationBackground(Theme.raised)
        .presentationCornerRadius(26)
        .task {
            match = await TitleMatcher.shared.match(torrent.filename)
            await vm.fetchDetails(id: torrent.id)
        }
    }
}
