#if os(iOS)
import UIKit
import WatchConnectivity
import SteveCore

/// UIKit lifecycle hooks for iOS/iPadOS. Live Activity and scene updates are driven
/// by `AppServices` and `AssistantViewModel` through SwiftUI scene phases.
final class IOSAppDelegate: NSObject, UIApplicationDelegate, WCSessionDelegate {
    private let session = WCSession.isSupported() ? WCSession.default : nil

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        session?.delegate = self
        session?.activate()
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        // Foreground-only wake word listening is enforced in AppServices.handleScenePhase.
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {}

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let action = message["action"] as? String, action == "ask",
              let prompt = message["prompt"] as? String, !prompt.isEmpty else {
            replyHandler(["status": "ignored"])
            return
        }
        var components = URLComponents()
        components.scheme = "steve"
        components.host = "ask"
        components.queryItems = [URLQueryItem(name: "q", value: prompt)]
        if let url = components.url {
            DispatchQueue.main.async {
                UIApplication.shared.open(url)
            }
        }
        replyHandler(["status": "sent"])
    }
}
#endif
