import SwiftUI
#if canImport(WeatherKit)
import WeatherKit
#endif

/// Shows Apple's required WeatherKit attribution: the official Apple Weather
/// mark and a link to Apple's legal attribution page.
///
/// WeatherKit returns the mark URLs through `weatherAttribution()`. When that
/// call is unavailable (for example before WeatherKit is provisioned), the view
/// falls back to an Apple Weather text label with the same legal link.
struct AppleWeatherAttributionView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var lightMarkURL: URL?
    @State private var darkMarkURL: URL?
    @State private var legalURL: URL? = URL(string: "https://weatherkit.apple.com/legal-attribution.html")

    private var markURL: URL? {
        colorScheme == .dark ? (darkMarkURL ?? lightMarkURL) : (lightMarkURL ?? darkMarkURL)
    }

    var body: some View {
        HStack(spacing: 6) {
            if let markURL {
                AsyncImage(url: markURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else {
                        fallbackMark
                    }
                }
                .frame(height: 14)
                .accessibilityHidden(true)
            } else {
                fallbackMark
                    .accessibilityHidden(true)
            }
            if let legalURL {
                Link("Weather data provided by Apple Weather", destination: legalURL)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("Weather data provided by Apple Weather")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("weather.appleAttribution")
        .task {
            await loadAttribution()
        }
    }

    private var fallbackMark: some View {
        HStack(spacing: 2) {
            Image(systemName: "apple.logo")
            Text("Weather")
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
    }

    @MainActor
    private func loadAttribution() async {
        #if canImport(WeatherKit)
        if let attribution = try? await WeatherService.shared.attribution {
            lightMarkURL = attribution.combinedMarkLightURL
            darkMarkURL = attribution.combinedMarkDarkURL
            legalURL = attribution.legalPageURL
        }
        #endif
    }
}
