import CrateDiggerCore
import SwiftUI

/// How music is sent to the device, what was tried on it, and how CrateDigger
/// knows it and keeps it.
struct SetupPage: View {
    @EnvironmentObject private var pages: DevicePagesModel

    var body: some View {
        if let values = pages.overview, let setup = values.setup {
            let id = values.profile.id
            GeometryReader { room in
                SetupPageContent(setup: setup, profile: values.profile, fields: pages.textFields, room: room.size,
                                 boundFor: pages.boundForSpot.flatMap { $0.profileID == id ? $0.part : nil },
                                 isUp: { pages.spotIsUp(profileID: id) }, press: pages.press)
            }
            // What is opened belongs to one device.
            .id(id)
        }
    }
}

private struct SetupPageContent: View {
    let setup: SetupPageValues
    let profile: ExternalDeviceProfile
    let fields: DeviceTextFields
    let room: CGSize
    let boundFor: DevicePageSpot.Part?
    let isUp: () -> Void
    let press: (DevicePagePress) -> Void

    private static let messageHeight: CGFloat = 54
    private var isWide: Bool { room.width >= 860 }
    private var height: CGFloat { max(0, room.height - (setup.message == nil ? 0 : Self.messageHeight)) }
    private func pressPage(_ action: DevicePageAction) { press(.page(action)) }

    var body: some View {
        VStack(spacing: 0) {
            if let message = setup.message {
                DeviceMessageBoard(message: message, main: setup.mainKey, press: pressPage)
                    .padding(.horizontal, DevicePageMetrics.inset)
                    .frame(height: Self.messageHeight, alignment: .bottom)
            }
            ScrollViewReader { scroller in
                DevicePageScroll(height: height) {
                    let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 26))
                        : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                    layout {
                        // Its own height, or a shorter column would be squeezed to that of the other.
                        left.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        right.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, DevicePageMetrics.inset)
                    .padding(.vertical, 18)
                }
                .bringsUp(boundFor, in: scroller, isUp: isUp)
            }
        }
        // Another window or app came to the front, and is not to be asked over.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in fields.commit(asks: false) }
        .onDisappear { fields.commit() }
    }

    private var left: some View {
        VStack(alignment: .leading, spacing: 14) {
            FirmwarePartTitle("How music is sent", note: SetupPageValues.Sending.lead)
            SetupSendingBoard(sending: setup.sending, main: setup.mainKey, press: press)
            SetupTriesBoard(tries: setup.tries) { press(.card($0)) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How music is sent")
    }

    private var right: some View {
        VStack(alignment: .leading, spacing: 14) {
            FirmwarePartTitle(setup.device.title, note: setup.device.lead)
            SetupDeviceBoard(device: setup.device, profile: profile, fields: fields, main: setup.mainKey, press: press)
            SetupUpkeepBoard(upkeep: setup.upkeep, main: setup.mainKey, press: press)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(setup.device.title)
    }
}

extension View {
    /// Scrolls to what the page is bound for, when it comes up and later.
    func bringsUp(_ part: DevicePageSpot.Part?, in scroller: ScrollViewProxy, isUp: @escaping () -> Void) -> some View {
        modifier(BringsUp(part: part, scroller: scroller, isUp: isUp))
    }
}

private struct BringsUp: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let part: DevicePageSpot.Part?
    let scroller: ScrollViewProxy
    let isUp: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { bringUp(part) }
            .onChange(of: part, perform: bringUp)
    }

    private func bringUp(_ part: DevicePageSpot.Part?) {
        guard let part else { return }
        // Once everything is in place.
        DispatchQueue.main.async {
            withAnimation(CarbonMotion.layout(CarbonMotion.panel, reduceMotion: reduceMotion)) {
                scroller.scrollTo(part, anchor: .center)
            }
            isUp()
        }
    }
}
