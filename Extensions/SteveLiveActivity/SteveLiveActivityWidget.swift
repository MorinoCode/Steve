import ActivityKit
import SwiftUI
import WidgetKit
import SteveCore

/// Live Activity widget extension: Dynamic Island (compact, minimal, expanded) and
/// the Lock Screen presentation for Steve's live status and lip-sync waveform.
@main
struct SteveLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        SteveLiveActivityWidget()
    }
}

struct SteveLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SteveActivityAttributes.self) { context in
            LockScreenLiveView(state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.45))
                .activitySystemActionForegroundColor(context.state.accentColor.color)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    MiniAvatarView(
                        primary: context.state.primaryColor,
                        accent: context.state.accentColor,
                        status: context.state.status,
                        amplitude: context.state.amplitude,
                        size: 44
                    )
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Steve")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(context.state.accentColor.color)
                        Text(context.state.status.statusTitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(context.state.statusText)
                            .font(.subheadline)
                            .lineLimit(2)
                        if let detail = context.state.detail, !detail.isEmpty {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        LiveWaveformView(
                            amplitude: context.state.amplitude,
                            isActive: context.state.status == .speaking || context.state.status == .listening,
                            tint: context.state.accentColor.color
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                }
            } compactLeading: {
                MiniAvatarView(
                    primary: context.state.primaryColor,
                    accent: context.state.accentColor,
                    status: context.state.status,
                    amplitude: context.state.amplitude,
                    size: 22
                )
            } compactTrailing: {
                Image(systemName: context.state.status.symbolName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(context.state.accentColor.color)
            } minimal: {
                MiniAvatarView(
                    primary: context.state.primaryColor,
                    accent: context.state.accentColor,
                    status: context.state.status,
                    amplitude: context.state.amplitude,
                    size: 22
                )
            }
            .keylineTint(context.state.accentColor.color)
        }
    }
}

private struct LockScreenLiveView: View {
    let state: SteveActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 14) {
            MiniAvatarView(
                primary: state.primaryColor,
                accent: state.accentColor,
                status: state.status,
                amplitude: state.amplitude,
                size: 52
            )
            VStack(alignment: .leading, spacing: 4) {
                Text("Steve")
                    .font(.headline)
                    .foregroundStyle(state.accentColor.color)
                Text(state.statusText)
                    .font(.subheadline)
                    .lineLimit(2)
                if let detail = state.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            LiveWaveformView(
                amplitude: state.amplitude,
                isActive: state.status == .speaking || state.status == .listening,
                tint: state.accentColor.color
            )
        }
        .padding(16)
    }
}

/// Compact waveform used inside Live Activities (mirrors the in-app waveform).
private struct LiveWaveformView: View {
    var amplitude: Double
    var isActive: Bool
    var tint: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !isActive)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule()
                        .fill(tint)
                        .frame(width: 3, height: height(index: index, time: time))
                }
            }
            .frame(height: 24)
        }
    }

    private func height(index: Int, time: TimeInterval) -> CGFloat {
        let wave = 0.5 + 0.5 * sin(time * 6.0 + Double(index) * 0.9)
        let base = isActive ? 0.25 + 0.75 * min(max(amplitude, 0), 1) : 0.2
        return CGFloat(4 + 20 * base * (0.35 + 0.65 * wave))
    }
}

private extension SteveActivityStatus {
    var statusTitle: String {
        switch self {
        case .dormant: return "Idle"
        case .emerging: return "Waking up"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .speaking: return "Speaking"
        case .dismissing: return "Goodbye"
        }
    }

    var symbolName: String {
        switch self {
        case .dormant: return "sparkles"
        case .emerging: return "sparkles"
        case .listening: return "mic.fill"
        case .thinking: return "ellipsis.bubble.fill"
        case .speaking: return "speaker.wave.2.fill"
        case .dismissing: return "sparkles"
        }
    }
}
