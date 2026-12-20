import SwiftUI
import WidgetKit
import AppIntents

/// Control Center / Lock Screen control (iOS 18+) that opens Steve and starts listening.
struct SteveQuickAskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.steve.assistant.widgets.control") {
            ControlWidgetButton(action: OpenSteveIntent()) {
                Label("Ask Steve", systemImage: "sparkles")
            }
        }
        .displayName("Ask Steve")
        .description("Open Steve and start listening.")
    }
}
