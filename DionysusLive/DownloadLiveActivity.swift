import ActivityKit
import SwiftUI
import WidgetKit

@main
struct DionysusLiveBundle: WidgetBundle {
    var body: some Widget { DownloadLiveActivity() }
}

struct DownloadLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadAttributes.self) { ctx in
            LockScreenDownload(attrs: ctx.attributes, state: ctx.state)
                .activityBackgroundTint(Theme.page.opacity(0.92))
                .activitySystemActionForegroundColor(Theme.ink)
                .widgetURL(URL(string: "dionysus://library?item=\(ctx.attributes.mediaKey)"))
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LivePoster(name: ctx.attributes.poster).frame(width: 44, height: 66).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Group {
                        if s.done { DoneDot(size: 30) }
                        else if s.failed { FailDot(size: 30) }
                        else { Percent(value: s.progress, size: 22) }
                    }
                    .frame(maxHeight: .infinity).padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(ctx.attributes.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        BadgeRow(attrs: ctx.attributes, compact: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        if s.failed { ProblemLine(state: s) } else { LiveBar(state: s) }
                        HStack { Chips(state: s); Spacer(); StageDots(stage: s.stage) }
                    }
                    .padding(.horizontal, 6).padding(.top, 4)
                }
            } compactLeading: {
                RingGrape(state: s, size: 22)
            } compactTrailing: {
                if s.done { Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.ivy) }
                else if s.failed { Image(systemName: "exclamationmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.danger) }
                else { Percent(value: s.progress, size: 13) }
            } minimal: {
                RingGrape(state: s, size: 22)
            }
            .widgetURL(URL(string: "dionysus://library?item=\(ctx.attributes.mediaKey)"))
            .keylineTint(Theme.wine)
        }
    }
}

