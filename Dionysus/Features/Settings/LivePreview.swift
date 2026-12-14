#if DEBUG
import SwiftUI

/// DEBUG -livePreview: the Live Activity's Lock Screen and Dynamic Island views, in four states.
struct LivePreview: View {
    let item: MediaItem
    private var attrs: DownloadAttributes { .init(torrentId: "p", title: item.title, badge: "S6 E2", quality: "2160p", hdr: "Vision", poster: "\(item.key).jpg", mediaKey: item.key) }
    private let states: [DownloadAttributes.ContentState] = [
        .init(progress: 0.04, speed: 0, seeders: 210, stage: 1),
        .init(progress: 0.62, speed: 18_400_000, seeders: 210, stage: 2, eta: 100),
        .init(progress: 1, speed: 0, seeders: 0, stage: 3),
        .init(progress: 0.3, speed: 0, seeders: 0, stage: -1, problemTitle: "Dead torrent", problemDetail: "Nobody is seeding it. Pick another source."),
    ]
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                    LockScreenDownload(attrs: attrs, state: s)
                        .background(Theme.page.opacity(0.92), in: RoundedRectangle(cornerRadius: 24))
                }
                HStack(spacing: 10) {
                    ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                        HStack {
                            RingGrape(state: s, size: 22)
                            Spacer()
                            if s.done { Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.ivy) }
                            else if s.failed { Image(systemName: "exclamationmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.danger) }
                            else { Percent(value: s.progress, size: 13) }
                        }
                        .padding(.horizontal, 8).frame(width: 84, height: 34).background(.black, in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 10).padding(.top, 70)
        }
        .background(LinearGradient(colors: [Color(red: 0.25, green: 0.2, blue: 0.35), Color(red: 0.1, green: 0.1, blue: 0.2)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }
}
#endif
