import AppKit
import CrateDiggerCore
import SwiftUI

/// The + that adds a device, beside DEVICES in SOURCES and in Preferences:
/// what is connected and not added yet, then the kinds to add by hand.
///
/// An AppKit menu, because SwiftUI builds a `Menu` when it likes: what is
/// connected is looked for only when this one is opened.
struct AddDeviceMenu<Label: View>: View {
    /// What is connected and not added yet (`LibraryViewModel.devicesToAdd`).
    let find: () async -> [ExternalDeviceProfile]
    let add: (ExternalDeviceProfile) -> Void
    @ViewBuilder let label: () -> Label

    @State private var anchor = NSView()
    @State private var isOpening = false

    var body: some View {
        Button(action: open, label: label)
            .background(AnchorView(view: anchor))
            .accessibilityLabel("Add a device")
    }

    private func open() {
        guard !isOpening else { return }
        isOpening = true
        Task { @MainActor in
            let connected = await find()
            // From the run loop: an open menu inside a task would hold up all
            // other work on the main actor.
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated {
                    isOpening = false
                    guard anchor.window != nil else { return }
                    AddDeviceNSMenu(connected: connected, add: add).popUp(
                        positioning: nil, at: NSPoint(x: 0, y: -6), in: anchor)
                }
            }
        }
    }

    private struct AnchorView: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ view: NSView, context: Context) {}
    }
}

@MainActor
final class AddDeviceNSMenu: NSMenu {
    private let add: (ExternalDeviceProfile) -> Void
    private var profiles: [ExternalDeviceProfile] = []

    init(connected: [ExternalDeviceProfile], add: @escaping (ExternalDeviceProfile) -> Void) {
        self.add = add
        super.init(title: "")
        if !connected.isEmpty {
            addHeading("Detected")
            for profile in connected { addDevice("\(profile.name) (\(profile.kind.title))", profile) }
            addItem(.separator())
        }
        addHeading("Add by hand")
        addDevice("External Storage", .genericStorage())
        addDevice("SD Card Player", .sdCard())
        addDevice("Rockbox iPod", .rockboxIPod())
        addDevice("Direct File Player", .directFilePlayer())
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    private func addHeading(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        addItem(item)
    }

    private func addDevice(_ title: String, _ profile: ExternalDeviceProfile) {
        let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
        item.target = self
        item.tag = profiles.count
        profiles.append(profile)
        addItem(item)
    }

    @objc private func choose(_ item: NSMenuItem) { add(profiles[item.tag]) }
}
