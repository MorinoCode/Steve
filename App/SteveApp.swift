import SwiftUI
import SteveCore

@MainActor
@main
struct SteveApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    #else
    @UIApplicationDelegateAdaptor(IOSAppDelegate.self) private var appDelegate
    #endif

    private let services = AppServices.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .steveEnvironment(services)
        }
        #if os(macOS)
        .defaultSize(width: 1120, height: 780)
        .commands {
            CommandMenu("Steve") {
                Button("Call Steve") {
                    NotificationCenter.default.post(name: .steveCallCompanion, object: nil)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])

                Button("Show Floating Steve") {
                    NotificationCenter.default.post(name: .steveToggleAssistant, object: nil)
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])

                Button("Ask Steve") {
                    NotificationCenter.default.post(name: .steveStartListening, object: nil)
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("Send Clipboard to Steve") {
                    enqueueClipboardForSteve()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])
            }
        }
        #endif
    }
}
