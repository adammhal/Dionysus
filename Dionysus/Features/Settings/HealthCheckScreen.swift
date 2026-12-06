import SwiftUI

/// Checks every Real-Debrid file still plays. One ring while it runs; flagged titles after, with their posters.
struct HealthCheckScreen: View {
    @StateObject private var vm = LibraryHealthCheckViewModel()
    @Environment(\.dismiss) private var dismiss
    private var progress: Double {
        switch vm.state { case .checking(let c, let t): return t > 0 ? Double(c) / Double(t) : 0; case .done: return 1; default: return 0 }
    }
    private var counts: (Int, Int) {
        switch vm.state { case .checking(let c, let t): return (c, t); case .done(let c): return (c, c); default: return (0, 0) }
    }
    private var running: Bool { if case .checking = vm.state { return true }; if case .fetchingList = vm.state { return true }; return false }
    private var done: Bool { if case .done = vm.state { return true }; return false }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Text("Health check").font(.system(size: 32, weight: .bold)).tracking(-0.5).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 56)
                ZStack {
                    Circle().stroke(Color.white.opacity(0.08), lineWidth: 10)
                    Circle().trim(from: 0, to: progress).stroke(done && vm.results.isEmpty ? Theme.ivy : Theme.wine, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90)).animation(Theme.standard, value: progress)
                    if done && vm.results.isEmpty {
                        Image(systemName: "checkmark").font(.system(size: 54, weight: .heavy)).foregroundStyle(Theme.ivy).transition(.scale.combined(with: .opacity))
                    } else if done {
                        VStack(spacing: 4) {
                            Text("\(vm.results.count)").font(.system(size: 52, weight: .bold)).contentTransition(.numericText()).foregroundStyle(Theme.danger)
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger)
                        }
                    } else if running {
                        VStack(spacing: 2) {
                            Text("\(counts.0)").font(.system(size: 46, weight: .bold)).monospacedDigit().contentTransition(.numericText()).animation(Theme.standard, value: counts.0)
                            Text("of \(counts.1)").font(.system(size: 15)).foregroundStyle(Theme.ink2).monospacedDigit()
                        }
                    } else {
                        Image(systemName: "stethoscope").font(.system(size: 44, weight: .semibold)).foregroundStyle(Theme.ink2)
                    }
                }
                .frame(width: 210, height: 210)
                .sensoryFeedback(.success, trigger: done)

                if case .failed(let m) = vm.state {
                    HStack(spacing: 8) { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger); Text(m).font(.system(size: 14)).foregroundStyle(Theme.ink2) }
                }
                Button { running ? vm.cancel() : vm.start() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: running ? "stop.fill" : done ? "arrow.clockwise" : "play.fill").contentTransition(.symbolEffect(.replace))
                        Text(running ? "Stop" : done ? "Again" : "Start")
                    }
                    .frame(maxWidth: 240)
                }
                .buttonStyle(PrimaryCapsuleStyle())

                LazyVStack(spacing: 10) {
                    ForEach(vm.results) { r in FlaggedCard(result: r) }
                }
                .animation(Theme.enter, value: vm.results.count)
            }
            .padding(.horizontal, 20).padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .background(Theme.page)
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topLeading) { Button { dismiss() } label: { GlassCircle(systemName: "chevron.left", size: 44) }.buttonStyle(.plain).padding(.leading, 16).padding(.top, 4) }
    }
}

struct FlaggedCard: View {
    let result: TorrentHealthResult
    @State private var match: MediaItem?
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ArtFill(url: tmdbURL(match?.posterPath, "w185"), height: 84).frame(width: 56).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 8) {
                Text(match?.title ?? TitleMatcher.parse(result.torrentName).title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                ForEach(result.flaggedFiles.prefix(4)) { f in
                    HStack(spacing: 6) {
                        Image(systemName: f.reason == .infringing ? "shield.slash.fill" : "wifi.slash").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white).frame(width: 20, height: 20).background(Theme.danger, in: Circle())
                        Text((f.filename as NSString).lastPathComponent).font(.system(size: 12)).foregroundStyle(Theme.ink2).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12).background(Theme.tile, in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.hair))
        .task { match = await TitleMatcher.shared.match(result.torrentName) }
    }
}
