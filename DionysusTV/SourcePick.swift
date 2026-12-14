import SwiftUI

/// Choosing the source Play will use (Adam, 2026-12-13): a page of its own, with room to compare, filter and
/// search. Selecting a source does not play it; it becomes the one Play opens. The recommended one is marked.
struct SourcePick: View {
    let request: SourcesRequest
    let chosen: String?
    let pick: (Torrent) -> Void
    @StateObject private var model: SourcesModel
    @Environment(\.dismiss) private var dismiss
    @State private var filter = "All"
    @State private var query = ""
    @FocusState private var focus: String?

    init(request: SourcesRequest, chosen: String?, pick: @escaping (Torrent) -> Void) {
        self.request = request; self.chosen = chosen; self.pick = pick
        _model = StateObject(wrappedValue: SourcesModel(request: request))
    }

    private static func res(_ t: Torrent) -> String {
        let n = (t.quality ?? "") + " " + t.name
        if n.range(of: #"2160|4K|UHD"#, options: [.regularExpression, .caseInsensitive]) != nil { return "4K" }
        if n.contains("1080") { return "1080p" }
        if n.contains("720") { return "720p" }
        return "SD"
    }
    private static func tags(_ t: Torrent) -> [String] {
        let n = t.name
        var out = [res(t)]
        if n.range(of: #"\bDV\b|Dolby.?Vision"#, options: [.regularExpression, .caseInsensitive]) != nil { out.append("Dolby Vision") }
        else if n.range(of: "HDR", options: .caseInsensitive) != nil { out.append("HDR") }
        if n.range(of: "REMUX", options: .caseInsensitive) != nil { out.append("REMUX") }
        else if n.range(of: #"WEB.?DL|WEBRip"#, options: [.regularExpression, .caseInsensitive]) != nil { out.append("WEB") }
        else if n.range(of: #"BluRay|BDRip"#, options: [.regularExpression, .caseInsensitive]) != nil { out.append("BluRay") }
        if n.range(of: "Atmos", options: .caseInsensitive) != nil { out.append("Atmos") }
        return out
    }

    private var filters: [String] {
        let have = Set(model.rows.map(Self.res))
        return ["All"] + ["4K", "1080p", "720p", "SD"].filter(have.contains)
    }
    private var shown: [Torrent] {
        model.rows.filter { (filter == "All" || Self.res($0) == filter) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            V1.page.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(request.item.title).font(.system(size: 52, weight: .bold)).foregroundStyle(V1.ink)
                    Text(model.target).font(.system(size: 26, weight: .semibold)).foregroundStyle(Theme.lamp)
                }
                HStack(spacing: 12) {
                    ForEach(filters, id: \.self) { f in
                        Button { withAnimation(V1.fade) { filter = f } } label: { Text(f) }
                            .buttonStyle(ChipPill(on: filter == f, dim: false))
                            .focused($focus, equals: "f-" + f)
                    }
                }
                .focusSection()
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if model.loading && model.rows.isEmpty {
                            ForEach(0..<5, id: \.self) { _ in RoundedRectangle(cornerRadius: 22).fill(Color.white.opacity(0.05)).frame(height: 96) }
                        }
                        ForEach(shown) { t in
                            Button { pick(t); dismiss() } label: { row(t) }
                                .buttonStyle(RowPress(on: t.id == chosen))
                                .focused($focus, equals: t.id)
                        }
                    }
                    .padding(.vertical, 12)
                }
                .scrollClipDisabled()
            }
            .padding(.horizontal, V1.margin).padding(.top, 70)
        }
        .searchable(text: $query, placement: .automatic, prompt: "Search sources")
        .task {
            await model.load()
            // the one in use, else the recommended one, is where focus starts
            focus = chosen ?? model.recommendedID ?? model.rows.first?.id
        }
    }

    private func row(_ t: Torrent) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ForEach(Self.tags(t), id: \.self) { tag in
                        Text(tag).font(.system(size: 19, weight: .semibold)).padding(.horizontal, 11).frame(height: 32)
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.28), lineWidth: 1.5))
                    }
                    if t.id == model.recommendedID {
                        Text("Recommended").font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.lamp)
                    }
                }
                Text(ReleaseName.readable(t.name)).font(.system(size: 22)).opacity(0.62).lineLimit(1)
            }
            Spacer(minLength: 20)
            VStack(alignment: .trailing, spacing: 8) {
                Text(t.size ?? "").font(.system(size: 24, weight: .semibold)).monospacedDigit()
                HStack(spacing: 8) {
                    if t.rdCached == true { Image(systemName: "bolt.fill").foregroundStyle(Theme.lamp) }
                    if let s = t.seeders { Text("\(s) seeds").opacity(0.62) }
                }
                .font(.system(size: 19, weight: .medium))
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 18)
        .frame(maxWidth: .infinity)
    }
}

/// A source row: quiet glass at rest, white and lifted in focus; the one in use has a lamp outline.
private struct RowPress: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, on: on) }
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let on: Bool
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : V1.ink)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(focused ? Color.white.opacity(0.95) : Color.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(on ? Theme.lamp.opacity(0.8) : .clear, lineWidth: 2))
                .scaleEffect(focused ? 1.015 : 1)
                .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 16, y: 8)
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: focused)
        }
    }
}
