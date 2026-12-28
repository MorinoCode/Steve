import WatchKit
import SwiftUI

/// Hosts the SwiftUI Quick Ask view as the watch's root interface.
class HostingController: WKHostingController<QuickAskView> {
    override var body: QuickAskView {
        QuickAskView()
    }
}
