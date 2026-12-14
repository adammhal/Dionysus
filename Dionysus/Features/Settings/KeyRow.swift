import SwiftUI

/// An API key: shows as dots; a tap opens it in place with paste and save. Saving turns the dots into an ivy check.
struct KeyRow: View {
    let title: String
    @Binding var key: String
    @State private var editing = false
    @State private var temp = ""
    @State private var saved = 0
    @FocusState private var focus: Bool

    var body: some View {
        VStack(spacing: 0) {
            Button { withAnimation(Theme.enter) { editing.toggle(); temp = ""; focus = editing } } label: {
                HStack {
                    Text(title).font(.system(size: 16))
                    Spacer()
                    if key.isEmpty { Image(systemName: "circle.dashed").foregroundStyle(Theme.ink3) }
                    else {
                        HStack(spacing: 4) { ForEach(0..<6, id: \.self) { _ in Circle().fill(Theme.ink3).frame(width: 6, height: 6) } }
                        Text(String(key.suffix(4))).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink2).monospaced()
                    }
                    Image(systemName: saved > 0 ? "checkmark.circle.fill" : "chevron.down")
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(saved > 0 ? Theme.ivy : Theme.ink3)
                        .rotationEffect(.degrees(editing && saved == 0 ? 180 : 0))
                }
                .frame(height: 52).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if editing {
                HStack(spacing: 8) {
                    SecureField("New key", text: $temp).focused($focus).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(.horizontal, 12).frame(height: 40).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    Button { temp = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? temp } label: {
                        Image(systemName: "doc.on.clipboard").frame(width: 40, height: 40).background(Color.white.opacity(0.09), in: Circle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        guard !temp.isEmpty else { return }
                        key = temp; temp = ""; focus = false
                        withAnimation(Theme.enter) { editing = false }
                        saved += 1
                        Task { try? await Task.sleep(for: .seconds(1.6)); withAnimation(Theme.standard) { saved = 0 } }
                    } label: {
                        Image(systemName: "checkmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(temp.isEmpty ? Theme.ink3 : Theme.ivyInk)
                            .frame(width: 40, height: 40).background(temp.isEmpty ? Color.white.opacity(0.09) : Theme.ivy, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 12)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .sensoryFeedback(.success, trigger: saved) { _, n in n > 0 }
    }
}
