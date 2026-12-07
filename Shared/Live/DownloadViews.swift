#if os(iOS) && canImport(ActivityKit)
import SwiftUI
import UIKit

// MARK: - Lock Screen

struct LockScreenDownload: View {
    let attrs: DownloadAttributes
    let state: DownloadAttributes.ContentState

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            LivePoster(name: attrs.poster).frame(width: 58, height: 87)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(attrs.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 6)
                    if state.done { DoneDot(size: 24) }
                    else if state.failed { FailDot(size: 24) }
                    else { Percent(value: state.progress, size: 15) }
                }
                BadgeRow(attrs: attrs, compact: false)
                if state.failed { ProblemLine(state: state) }
                else if state.done { ReadyLine() }
                else { LiveBar(state: state) }
                HStack(spacing: 8) {
                    if !state.done && !state.failed { Chips(state: state) }
                    Spacer(minLength: 0)
                    StageDots(stage: state.stage)
                }
            }
        }
        .padding(16)
    }
}

// MARK: - Pieces

/// The poster, read from the App Group, where the app saved it.
struct LivePoster: View {
    let name: String?
    var body: some View {
        Group {
            if let name, let url = LiveShared.posterURL(name), let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Theme.tile.overlay(GrapeMark(color: Theme.ink.opacity(0.18)).padding(10))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08), lineWidth: 1))
    }
}

struct BadgeRow: View {
    let attrs: DownloadAttributes
    let compact: Bool
    var body: some View {
        HStack(spacing: 5) {
            if let b = attrs.badge { FormatBadge(text: b, solid: true) }
            if let q = attrs.quality { FormatBadge(text: q == "2160p" ? "4K" : q.hasSuffix("p") ? String(q.dropLast()) : q) }
            if let h = attrs.hdr { FormatBadge(text: h) }
        }
    }
}

/// Wine at the start, ivy as it nears the end.
struct LiveBar: View {
    let state: DownloadAttributes.ContentState
    var body: some View {
        GeometryReader { g in
            let p = max(0.03, min(1, state.progress))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(LinearGradient(colors: [Theme.wine, Theme.grape, Theme.ivy], startPoint: .leading, endPoint: .trailing))
                    .mask(alignment: .leading) { Capsule().frame(width: g.size.width * p) }
            }
        }
        .frame(height: 7)
    }
}

struct ReadyLine: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.stack.fill").font(.system(size: 11, weight: .bold))
            Text("In Library").font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(Theme.ivyInk)
        .padding(.horizontal, 10).frame(height: 24)
        .background(Theme.ivy, in: Capsule())
    }
}

struct ProblemLine: View {
    let state: DownloadAttributes.ContentState
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(state.problemTitle ?? "Failed").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.danger)
            if let d = state.problemDetail { Text(d).font(.system(size: 11)).foregroundStyle(Theme.ink2).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Speed and time left, as chips; seeders as signal bars.
struct Chips: View {
    let state: DownloadAttributes.ContentState
    var body: some View {
        HStack(spacing: 6) {
            if state.speed > 0 { chip("arrow.down", LiveShared.speed(state.speed)) }
            if let eta = state.eta, eta > 0 { chip("clock", LiveShared.eta(eta)) }
            if state.seeders > 0 { SignalBars(seeds: state.seeders) }
        }
    }
    private func chip(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9, weight: .bold))
            Text(text).font(.system(size: 11, weight: .semibold)).monospacedDigit()
        }
        .foregroundStyle(Theme.ink2)
        .padding(.horizontal, 7).frame(height: 20)
        .background(Color.white.opacity(0.09), in: Capsule())
    }
}

/// Found, Queued, Downloading, Ready: four dots joined by a line.
struct StageDots: View {
    let stage: Int
    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { i in
                if i > 0 { Rectangle().fill(i <= stage ? (stage == 3 ? Theme.ivy : Theme.wine) : Color.white.opacity(0.18)).frame(width: 9, height: 2) }
                Circle()
                    .fill(stage == -1 ? Theme.danger.opacity(i == 0 ? 1 : 0.25) : i <= stage ? (stage == 3 ? Theme.ivy : Theme.wine) : Color.white.opacity(0.18))
                    .frame(width: i == max(stage, 0) ? 8 : 6, height: i == max(stage, 0) ? 8 : 6)
            }
        }
        .accessibilityLabel(["Found", "Queued", "Downloading", "Ready"][max(0, min(3, stage))])
    }
}

struct Percent: View {
    let value: Double
    let size: CGFloat
    var body: some View {
        Text("\(Int((value * 100).rounded()))%")
            .font(.system(size: size, weight: .bold)).monospacedDigit()
            .foregroundStyle(Theme.ink)
            .contentTransition(.numericText(value: value))
    }
}

/// The grape inside a ring that fills with progress.
struct RingGrape: View {
    let state: DownloadAttributes.ContentState
    let size: CGFloat
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.16), lineWidth: 2.5)
            Circle().trim(from: 0, to: state.done ? 1 : max(0.04, state.progress))
                .stroke(state.done ? Theme.ivy : state.failed ? Theme.danger : Theme.wine, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            GrapeMark(color: state.done ? Theme.ivy : Theme.grape).padding(size * 0.22)
        }
        .frame(width: size, height: size)
    }
}

struct FailDot: View {
    var size: CGFloat = 24
    var body: some View {
        Image(systemName: "exclamationmark").font(.system(size: size * 0.5, weight: .heavy))
            .foregroundStyle(.white).frame(width: size, height: size).background(Theme.danger, in: Circle())
    }
}

#endif
