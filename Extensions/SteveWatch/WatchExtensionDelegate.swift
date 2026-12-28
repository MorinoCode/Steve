import WatchKit
import WatchConnectivity
import SteveCore

/// WatchKit extension delegate. Sets up Watch Connectivity so the watch can
/// send quick-ask prompts to the iPhone app.
@main
class WatchExtensionDelegate: NSObject, WKExtensionDelegate {
    let sessionManager = WatchSessionManager.shared

    func applicationDidFinishLaunching() {
        // Set the SwiftUI root controller.
        if WKExtension.shared().rootController == nil {
            WKExtension.shared().rootController = HostingController(rootView: QuickAskView())
        }
        // Register the complication data source.
        CLKComplicationServer.sharedInstance().dataSource = ComplicationController()
        sessionManager.activate()
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            switch task {
            case let snapshotTask as WKSnapshotRefreshBackgroundTask:
                snapshotTask.setTaskCompleted(restoredDefaultState: true, estimatedExpiration: .now, userInfo: nil)
            case let connectivityTask as WKWatchConnectivityRefreshBackgroundTask:
                connectivityTask.setTaskCompleted(restoredDefaultState: true, estimatedExpiration: .now, userInfo: nil)
            case let urlSessionTask as WKURLSessionRefreshBackgroundTask:
                urlSessionTask.setTaskCompleted(restoredDefaultState: true, estimatedExpiration: .now, userInfo: nil)
            default:
                task.setTaskCompleted(restoredDefaultState: true, estimatedExpiration: .now, userInfo: nil)
            }
        }
    }
}

/// Manages Watch Connectivity between the watch and iPhone. Sends quick-ask
/// prompts to the iPhone app, which opens the `steve://ask` deep link.
final class WatchSessionManager: NSObject, WCSessionDelegate {
    static let shared = WatchSessionManager()

    private var session: WCSession? {
        WCSession.isSupported() ? WCSession.default : nil
    }

    private override init() {
        super.init()
    }

    func activate() {
        session?.delegate = self
        session?.activate()
    }

    /// Sends a quick-ask prompt to the iPhone app. The app opens the
    /// `steve://ask?q=...` deep link to start listening.
    func sendAsk(_ prompt: String) {
        guard let session, session.activationState == .activated else { return }
        let message: [String: Any] = ["action": "ask", "prompt": prompt]
        session.sendMessage(message, replyHandler: nil) { error in
            print("Watch session send error: \(error.localizedDescription)")
        }
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {}

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {}
}
