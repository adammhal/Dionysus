import SwiftUI
import UIKit
import AVKit

struct WatchProviderLogoView: View {
    let provider: WatchProviderDetail
    var body: some View {
        CachedAsyncImage(url: provider.logoPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w92\($0)") }) { phase in
             switch phase {
             case .success(let image):
                 image.resizable()
                      .aspectRatio(contentMode: .fit)
                      .frame(width: 50, height: 50)
                      .clipShape(RoundedRectangle(cornerRadius: 10))
                      .overlay(
                          RoundedRectangle(cornerRadius: 10)
                              .stroke(Color.white.opacity(0.1), lineWidth: 1)
                      )
                      .padding(.vertical, 4)
             default:
                 RoundedRectangle(cornerRadius: 10)
                      .fill(Color.gray.opacity(0.3))
                      .frame(width: 50, height: 50)
                      .padding(.vertical, 4)
             }
         }
    }
}

struct WatchProvidersView: View {
    // Make providers optional to handle loading/error states gracefully
    let providers: WatchProviderCountryResult?

    // Computed properties now handle the optional provider safely
    private var streamingProviders: [WatchProviderDetail] {
        (providers?.flatrate ?? []).sorted { $0.displayPriority ?? 99 < $1.displayPriority ?? 99 }
    }
    private var rentProviders: [WatchProviderDetail] {
        (providers?.rent ?? []).sorted { $0.displayPriority ?? 99 < $1.displayPriority ?? 99 }
    }
    private var buyProviders: [WatchProviderDetail] {
        (providers?.buy ?? []).sorted { $0.displayPriority ?? 99 < $1.displayPriority ?? 99 }
    }

    // Check if *any* providers exist
    private var hasAnyProviders: Bool {
        !(streamingProviders.isEmpty && rentProviders.isEmpty && buyProviders.isEmpty)
    }

    var body: some View {
         ScrollView {
             VStack(alignment: .leading, spacing: 20) {
                 // Only show sections if providers exist
                 if hasAnyProviders {
                     if !streamingProviders.isEmpty {
                         providerSection(title: "Stream", items: streamingProviders)
                     }
                     if !rentProviders.isEmpty {
                         providerSection(title: "Rent", items: rentProviders)
                     }
                     if !buyProviders.isEmpty {
                        providerSection(title: "Buy", items: buyProviders)
                     }

                     // Show JustWatch link only if there are providers
                     if let link = providers?.link, let url = URL(string: link) {
                         Link("View all options on JustWatch", destination: url)
                             .font(.caption)
                             .foregroundColor(.secondary)
                             .padding(.top, 10)
                             .frame(maxWidth: .infinity, alignment: .center)
                     }
                 } else {
                     // Show message if no providers were found (or if providers is nil)
                     Text("Not available on streaming, rent, or purchase services in your region.")
                         .font(.custom("Eurostile-Regular", size: 16))
                         .foregroundColor(.secondary)
                         .multilineTextAlignment(.center)
                         .padding()
                         .frame(maxWidth: .infinity, alignment: .center)
                 }
             }
             .padding()
         }
    }

    @ViewBuilder
    private func providerSection(title: String, items: [WatchProviderDetail]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.custom("Eurostile-Regular", size: 20))
                .foregroundStyle(.primary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 60))], spacing: 15) {
                 ForEach(items) { provider in
                     WatchProviderLogoView(provider: provider)
                 }
            }
        }
    }
}
