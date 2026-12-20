import SwiftUI
import WidgetKit
import SteveCore

/// Home Screen, Lock Screen, and Control Center entry points for Steve.
@main
struct SteveWidgetsBundle: WidgetBundle {
    var body: some Widget {
        SteveAvatarWidget()
        SteveQuickAskControl()
    }
}
