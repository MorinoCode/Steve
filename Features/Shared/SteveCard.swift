import SwiftUI

/// Dark pixel-styled card used across the studio, onboarding, and settings surfaces.
struct SteveCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: Content
    @Environment(AppServices.self) private var services

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SteveTheme.purple)
                Text(title)
                    .font(SteveTheme.heading(14))
                    .foregroundStyle(SteveTheme.textColor(highContrast: services.highContrastEnabled))
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(SteveTheme.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SteveTheme.border(highContrast: services.highContrastEnabled), lineWidth: 1)
        )
    }
}
