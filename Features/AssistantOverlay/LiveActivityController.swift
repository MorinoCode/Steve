import Foundation
import SteveCore
#if os(iOS)
import ActivityKit

/// ActivityKit's `Activity` supports updates from any task but is not marked
/// `Sendable` in the SDK, so this box carries it across the `Task` boundary.
private struct ActivityBox<Attributes: ActivityAttributes>: @unchecked Sendable {
    let activity: Activity<Attributes>
}
#endif

/// Manages the Dynamic Island / Lock Screen Live Activity on iOS.
/// All methods are safe no-ops when Live Activities are disabled or on macOS.
@MainActor
final class LiveActivityController {
    #if os(iOS)
    private var activity: Activity<SteveActivityAttributes>?
    #endif
    private var isEnabled = true
    private var lastStatus: SteveActivityStatus?
    private var lastAmplitude: Double = 0
    private var lastDetail: String?
    private var primary = RGBAColor.pixelWhite
    private var accent = RGBAColor.stevePurple

    /// UI tests disable Live Activities so no system Live Activity is requested.
    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
    }

    func configure(primary: RGBAColor, accent: RGBAColor) {
        self.primary = primary
        self.accent = accent
    }

    func update(status: SteveActivityStatus, statusText: String, amplitude: Double, detail: String? = nil) {
        guard isEnabled else { return }
        #if os(iOS)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let cleanDetail = detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedDetail = (cleanDetail?.isEmpty == false) ? cleanDetail : lastDetail
        let state = SteveActivityAttributes.ContentState(
            status: status,
            statusText: statusText,
            amplitude: min(max(amplitude, 0), 1),
            primaryColor: primary,
            accentColor: accent,
            detail: resolvedDetail
        )

        if let activity {
            if lastStatus == status {
                if status != .speaking { return }
                if abs(amplitude - lastAmplitude) < 0.12 { return }
            }
            lastStatus = status
            lastAmplitude = amplitude
            if let cleanDetail, !cleanDetail.isEmpty { lastDetail = cleanDetail }
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(60))
            let box = ActivityBox(activity: activity)
            Task {
                await box.activity.update(content)
            }
            return
        }

        guard status == .listening || status == .thinking || status == .speaking else { return }
        do {
            let attributes = SteveActivityAttributes()
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(60))
            activity = try Activity.request(attributes: attributes, content: content, pushType: nil)
            lastStatus = status
            lastAmplitude = amplitude
            if let cleanDetail, !cleanDetail.isEmpty { lastDetail = cleanDetail }
        } catch {
            // If Live Activities are not permitted, the in-app HUD still shows full status.
            SteveLog.logger(.ui).error("Live Activity request failed: \(error.localizedDescription, privacy: .public)")
            activity = nil
        }
        #else
        _ = status
        _ = statusText
        _ = amplitude
        #endif
    }

    func end() {
        guard isEnabled else { return }
        #if os(iOS)
        guard let activity else { return }
        self.activity = nil
        lastStatus = nil
        lastAmplitude = 0
        lastDetail = nil
        let state = SteveActivityAttributes.ContentState(
            status: .dormant,
            statusText: "Idle",
            amplitude: 0,
            primaryColor: primary,
            accentColor: accent,
            detail: nil
        )
        let box = ActivityBox(activity: activity)
        let content = ActivityContent(state: state, staleDate: nil)
        Task {
            await box.activity.end(content, dismissalPolicy: .after(.now.addingTimeInterval(4)))
        }
        #endif
    }
}
