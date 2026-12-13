import SwiftUI
import AetherEngine

@main
struct LabApp: App {
    /// One engine for the app's lifetime, as the engine asks.
    @State private var engine: AetherEngine = {
        do {
            let e = try AetherEngine()
            e.nativeAudioSessionActivationEnabled = true
            return e
        } catch { fatalError("AetherEngine failed to start: \(error)") }
    }()

    var body: some Scene {
        WindowGroup {
            LibraryList(engine: engine).preferredColorScheme(.dark)
        }
    }
}

/// Every downloaded file on Real-Debrid. Pick one to play it through the engine.
struct LibraryList: View {
    let engine: AetherEngine
    @State private var items: [RD.Torrent] = []
    @State private var problem: String?
    @State private var playing: RD.Torrent?
    @State private var words = ""
    @State private var instant: InstantPlay.Result?
    @State private var finding = false

    var body: some View {
        NavigationStack {
            List {
                // test 2: words in, video playing
                Section("Play anything") {
                    TextField("the bear s02e04, dune part two", text: $words).onSubmit { Task { await play(words) } }
                    if finding { Text("Finding an instant source…").foregroundStyle(.secondary) }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                ForEach(items) { t in
                    Button { playing = t } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t.filename).lineLimit(2)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(t.bytes), countStyle: .file) + "  ·  " + Self.kind(t.filename))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Dionysus Lab")
            .task { await load() }
            .refreshable { await load() }
        }
        .fullScreenCover(item: $playing) { t in
            PlayerScreen(engine: engine, torrent: t, instant: instant?.torrent.id == t.id ? instant : nil,
                         others: items.filter { $0.id != t.id && TMDBLang.cleanTitle($0.filename).lowercased() == TMDBLang.cleanTitle(t.filename).lowercased() })
        }
    }

    private func play(_ text: String) async {
        let w = text.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty, !finding else { return }
        finding = true; problem = nil
        do { let r = try await InstantPlay.run(w); instant = r; playing = r.torrent }
        catch { problem = error.localizedDescription }
        finding = false
    }

    private func load() async {
        do { items = try await RD.library(); problem = nil } catch { problem = error.localizedDescription }
        // -play "<part of a file name>": open that file at launch, for the simulator
        let args = ProcessInfo.processInfo.arguments
        // -instant "<words>": test 2 at launch
        if playing == nil, let i = args.firstIndex(of: "-instant"), i + 1 < args.count { await play(args[i + 1]); return }
        if playing == nil, let i = args.firstIndex(of: "-play"), i + 1 < args.count {
            playing = items.first { $0.filename.localizedCaseInsensitiveContains(args[i + 1]) }
        }
    }

    /// What the name says it is, to pick test files quickly.
    static func kind(_ n: String) -> String {
        let u = n.uppercased()
        var k: [String] = []
        if u.contains("2160P") || u.contains("4K") { k.append("4K") } else if u.contains("1080P") { k.append("1080p") }
        if u.range(of: #"\b(DV|DOVI)\b|DOLBY.?VISION"#, options: .regularExpression) != nil { k.append("DV") } else if u.contains("HDR") { k.append("HDR") }
        if u.contains("TRUEHD") { k.append("TrueHD") }
        if u.range(of: #"\bDTS"#, options: .regularExpression) != nil { k.append("DTS") }
        if u.contains("ATMOS") { k.append("Atmos") }
        if u.range(of: #"\bDDP|\bEAC3|E-AC-3"#, options: .regularExpression) != nil { k.append("E-AC3") }
        if u.hasSuffix(".MKV") || u.contains("MKV") { k.append("MKV") }
        return k.joined(separator: " ")
    }
}
