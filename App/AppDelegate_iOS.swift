#if os(iOS)
import UIKit
import SteveCore

/// UIKit lifecycle hooks for iOS/iPadOS. Live Activity and scene updates are driven
/// by `AppServices` and `AssistantViewModel` through SwiftUI scene phases.
final class IOSAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        // Foreground-only wake word listening is enforced in AppServices.handleScenePhase.
    }
}
#endif
