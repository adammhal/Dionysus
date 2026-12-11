import SwiftUI

@MainActor
final class LibraryModel: ObservableObject {
    struct File: Identifiable, Hashable {
        let torrent: RealDebridTorrent
        var item: MediaItem?
        var id: String { torrent.id }
        var name: String { ReleaseName.readable(torrent.filename) }
        var done: Bool { torrent.status == "downloaded" }
        var progress: Double { (torrent.progress ?? 0) / 100 }
        static func == (a: File, b: File) -> Bool { a.id == b.id && a.item?.key == b.item?.key && a.torrent.status == b.torrent.status }
        func hash(into h: inout Hasher) { h.combine(id) }
    }

    @Published var files: [File] = []
    @Published var error: Error?
    @Published var loaded = false
    /// The title on the set: the file in focus.
    @Published var stage: MediaItem?

    func load() async {
        do {
            let torrents = try await APIService.shared.fetchTorrents(page: 1)
            // show the wall at once, then fill in the titles
            if files.map(\.id) != torrents.map(\.id) { files = torrents.map { File(torrent: $0, item: nil) } }
            loaded = true
            error = nil
            await match()
        } catch {
            self.error = error
            loaded = true
        }
    }

    func match() async {
        for i in files.indices {
            let t = files[i].torrent
            let m = await TitleMatcher.shared.match(t.filename, hash: t.hash)
            if i < files.count, files[i].id == t.id, files[i].item?.key != m?.key { files[i].item = m }
        }
    }

    func delete(_ file: File) async {
        do {
            try await APIService.shared.deleteTorrent(id: file.id)
            withAnimation(TV.spring) { files.removeAll { $0.id == file.id } }
        } catch {
            self.error = error
        }
    }
}

/// Everything on Real-Debrid as a wall of posters. The set behind shows the one in focus.
/// Select one for its file, to fix its title or delete it.
struct LibraryView: View {
    @StateObject private var model = LibraryModel()
    @State private var open: LibraryModel.File?
    private let columns = Array(repeating: GridItem(.fixed(236), spacing: 46, alignment: .top), count: 6)

    var body: some View {
        NavigationStack {
            ZStack {
                HouseBackdrop(item: model.stage, dim: 0.5)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 34) {
                        HStack(alignment: .firstTextBaseline, spacing: 18) {
                            Text("Library").font(.system(size: 58, weight: .bold)).foregroundStyle(Theme.ink)
                            if !model.files.isEmpty {
                                Text("\(model.files.count)").font(.system(size: 30, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.lamp)
                            }
                        }
                        .padding(.leading, TV.margin)
                        if let error = model.error { ErrorBanner(error: error) }
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 64) {
                            if !model.loaded {
                                ForEach(0..<12, id: \.self) { _ in RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.06)).frame(width: 236, height: 354) }
                            }
                            ForEach(model.files) { f in
                                LibraryTile(file: f, onFocus: { if let item = f.item { model.stage = item } }) { open = f }
                            }
                        }
                        .padding(.horizontal, TV.margin)
                    }
                    .padding(.top, 70).padding(.bottom, 90)
                }
                .scrollClipDisabled()
            }
            .task { await model.load() }
            .onChange(of: MatchOverrides.shared.version) { _, _ in Task { await model.match() } }
            .fullScreenCover(item: $open) { f in
                LibraryFileView(file: f, onDelete: { Task { await model.delete(f) }; open = nil })
            }
        }
    }
}

/// A file on the wall: its poster with a lamp line while it downloads, its name while focused.
struct LibraryTile: View {
    let file: LibraryModel.File
    var onFocus: () -> Void = {}
    let action: () -> Void
    @State private var lit = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Button(action: action) {
                Group {
                    if let item = file.item { PosterCard(item: item, width: 236) }
                    else {
                        // no title found: the file's own name, until it is fixed
                        Theme.tile.frame(width: 236, height: 354)
                            .overlay(alignment: .topLeading) { GrapeMark(color: Theme.lamp.opacity(0.5)).frame(width: 34, height: 34).padding(20) }
                            .overlay(alignment: .bottomLeading) {
                                Text(file.name).font(.system(size: 21, weight: .semibold)).foregroundStyle(Theme.ink2).lineLimit(5).padding(20)
                            }
                    }
                }
                .overlay(alignment: .bottom) {
                    if !file.done {
                        Capsule().fill(.black.opacity(0.6)).frame(height: 8)
                            .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(Theme.lamp).frame(width: g.size.width * max(0.03, file.progress)) } }
                            .padding(14)
                    }
                }
            }
            .buttonStyle(LitCardStyle(onFocus: { f in lit = f; if f { onFocus() } }))
            Text(file.item?.title ?? file.name).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                .frame(width: 236, alignment: .leading)
                .opacity(lit ? 1 : 0)
                .animation(TV.spring, value: lit)
        }
    }
}

/// One file: its art, what it is, and the two things to do with it.
struct LibraryFileView: View {
    let file: LibraryModel.File
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var fixing = false
    @State private var confirm = false
    @State private var item: MediaItem?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            HouseBackdrop(item: item ?? file.item, dim: 0.2)
            VStack(alignment: .leading, spacing: 24) {
                if let shown = item ?? file.item { TitleMark(item: shown, maxWidth: 700, maxHeight: 200) }
                Text(file.name).font(.system(size: 25)).foregroundStyle(Theme.ink2).lineLimit(2).frame(maxWidth: 1100, alignment: .leading)
                HStack(spacing: 16) {
                    TVChip(text: ByteCountFormatter.string(fromByteCount: Int64(file.torrent.bytes), countStyle: .file), solid: true)
                    if file.done { Label("Ready", systemImage: "checkmark.circle.fill").font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.ivy) }
                    else { Text(file.torrent.statusLabel + (file.torrent.status == "downloading" ? "  \(Int(file.progress * 100))%" : ""))
                        .font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.lamp) }
                }
                HStack(spacing: 26) {
                    Button { fixing = true } label: { Label(MatchOverrides.shared.isSet(file.torrent.hash) ? "Change title" : "Fix title", systemImage: "arrow.triangle.2.circlepath") }
                        .buttonStyle(ActionStyle())
                    Button { confirm = true } label: { Label("Delete", systemImage: "trash") }
                        .buttonStyle(ActionStyle())
                }
                .padding(.top, 10)
            }
            .padding(.leading, TV.margin).padding(.bottom, 110)
        }
        .confirmationDialog("Delete from Real-Debrid?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: onDelete)
            Button("Keep", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $fixing) {
            FixTitleView(file: file) { picked in
                MatchOverrides.shared.set(picked, for: file.torrent.hash)
                withAnimation(TV.spring) { item = picked }
                fixing = false
            }
        }
    }
}

/// Which title is this file? Search and pick; only this file changes.
struct FixTitleView: View {
    let file: LibraryModel.File
    let onPick: (MediaItem?) -> Void
    @State private var query = ""
    @State private var results: [MediaItem] = []
    private let columns = Array(repeating: GridItem(.fixed(236), spacing: 46, alignment: .top), count: 6)

    var body: some View {
        NavigationStack {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 30) {
                    Text(file.name).font(.system(size: 24)).foregroundStyle(Theme.ink3).lineLimit(1).padding(.horizontal, TV.margin)
                    if MatchOverrides.shared.isSet(file.torrent.hash) {
                        Button { onPick(nil) } label: { Text("Use the automatic match") }.buttonStyle(ActionStyle()).padding(.leading, TV.margin)
                    }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 56) {
                        ForEach(results) { r in
                            VStack(alignment: .leading, spacing: 14) {
                                Button { onPick(r) } label: { PosterCard(item: r, width: 236) }.buttonStyle(LitCardStyle())
                                Text(r.title).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                Text([r.isShow ? "Show" : "Movie", r.year].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.system(size: 20)).foregroundStyle(Theme.ink3)
                            }
                            .frame(width: 236, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, TV.margin)
                }
                .padding(.vertical, 50)
            }
            .background(Theme.page.ignoresSafeArea())
            .searchable(text: $query, prompt: "Which title is it?")
            .onAppear { query = TitleMatcher.parse(file.torrent.filename).title }
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(300))
                let q = query.trimmingCharacters(in: .whitespaces)
                guard !q.isEmpty else { results = []; return }
                let found = (try? await APIService.shared.searchAll(query: q)) ?? []
                withAnimation(TV.spring) { results = found }
            }
        }
    }
}
