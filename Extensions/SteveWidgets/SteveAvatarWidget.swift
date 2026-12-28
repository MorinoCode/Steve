import SwiftUI
import WidgetKit
import SteveCore

/// Widget timeline entry built from the avatar colors written by the app into the
/// shared App Group defaults.
struct SteveWidgetEntry: TimelineEntry {
    let date: Date
    let primary: RGBAColor
    let accent: RGBAColor
    let prompt: String
    let lastReply: String?
    let nextTimer: String?
    let weather: String?
}

struct SteveWidgetProvider: TimelineProvider {
    static let kind = "SteveAvatarWidget"

    func placeholder(in context: Context) -> SteveWidgetEntry {
        SteveWidgetEntry(
            date: Date(),
            primary: .pixelWhite,
            accent: .stevePurple,
            prompt: "Ask Steve anything",
            lastReply: nil,
            nextTimer: nil,
            weather: nil
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (SteveWidgetEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SteveWidgetEntry>) -> Void) {
        let entry = currentEntry()
        let refresh = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date().addingTimeInterval(3600)
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }

    private func currentEntry() -> SteveWidgetEntry {
        let snapshot = SteveSharedStorage.widgetSnapshot()
        let primary = snapshot.primary.flatMap(RGBAColor.init(hex:)) ?? .silver
        let accent = snapshot.accent.flatMap(RGBAColor.init(hex:)) ?? .stevePurple
        let prompt = snapshot.prompt ?? "Ask Steve anything"
        func clean(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        return SteveWidgetEntry(
            date: Date(),
            primary: primary,
            accent: accent,
            prompt: prompt,
            lastReply: clean(snapshot.lastReply),
            nextTimer: clean(snapshot.nextTimer),
            weather: clean(snapshot.weather)
        )
    }
}

/// Small/medium Home Screen widget plus Lock Screen accessory widgets.
struct SteveAvatarWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SteveWidgetProvider.kind, provider: SteveWidgetProvider()) { entry in
            SteveWidgetEntryView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [entry.accent.color.opacity(0.38), Color.black.opacity(0.88)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
        }
        .configurationDisplayName("Steve")
        .description("Tap to talk to Steve or ask a quick question.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}

struct SteveWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SteveWidgetEntry

    var body: some View {
        content
            .widgetURL(SteveSharedStorage.openURL())
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                MiniAvatarView(primary: entry.primary, accent: entry.accent, status: .dormant, size: 34)
            }
        case .accessoryRectangular:
            HStack(spacing: 8) {
                MiniAvatarView(primary: entry.primary, accent: entry.accent, status: .dormant, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Steve").font(.headline)
                    Text(entry.prompt)
                        .font(.caption)
                        .lineLimit(2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        case .systemMedium:
            HStack(spacing: 14) {
                MiniAvatarView(primary: entry.primary, accent: entry.accent, status: .listening, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Steve")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                    if let reply = entry.lastReply, SteveSharedStorage.widgetShowLastReply {
                        Text(reply)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(2)
                    } else if SteveSharedStorage.widgetShowLastReply {
                        Text(entry.prompt)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(2)
                    }
                    if let timer = entry.nextTimer, SteveSharedStorage.widgetShowTimer {
                        Label(timer, systemImage: "timer")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(entry.accent.color)
                            .lineLimit(1)
                    } else if let weather = entry.weather, SteveSharedStorage.widgetShowWeather {
                        Label(weather, systemImage: "cloud.sun.fill")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                    }
                    Label("Tap to talk", systemImage: "mic.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(entry.accent.color)
                }
                Spacer(minLength: 0)
            }
        case .systemLarge:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    MiniAvatarView(primary: entry.primary, accent: entry.accent, status: .listening, size: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Steve")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                        if SteveSharedStorage.widgetShowLastReply {
                            Text(entry.prompt)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if let reply = entry.lastReply, SteveSharedStorage.widgetShowLastReply {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Last reply")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(entry.accent.color)
                        Text(reply)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(4)
                    }
                }
                if let timer = entry.nextTimer, SteveSharedStorage.widgetShowTimer {
                    Label(timer, systemImage: "timer")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(entry.accent.color)
                        .lineLimit(1)
                }
                if let weather = entry.weather, SteveSharedStorage.widgetShowWeather {
                    Label(weather, systemImage: "cloud.sun.fill")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Label("Tap to talk", systemImage: "mic.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(entry.accent.color)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        default:
            VStack(spacing: 6) {
                MiniAvatarView(primary: entry.primary, accent: entry.accent, status: .listening, size: 54)
                Text("Steve")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(entry.prompt)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if let timer = entry.nextTimer {
                    Label(timer, systemImage: "timer")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(entry.accent.color)
                        .lineLimit(1)
                } else if let weather = entry.weather {
                    Label(weather, systemImage: "cloud.sun.fill")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                }
                Label("Tap to talk", systemImage: "mic.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(entry.accent.color)
            }
        }
    }
}
