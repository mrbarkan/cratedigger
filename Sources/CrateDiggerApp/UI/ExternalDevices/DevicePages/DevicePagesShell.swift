import CrateDiggerCore
import SwiftUI

/// What a page draws in place of the browser's columns. It observes
/// `DevicePagesModel` and not `LibraryViewModel`, so playback does not draw
/// it again.
struct DevicePageContent: View {
    let page: DevicePage

    var body: some View {
        switch page {
        case .overview: OverviewPage()
        // Browse is the browser itself; the others are not built yet.
        case .browse, .music, .artwork, .firmware, .settings, .setup: EmptyView()
        }
    }
}
