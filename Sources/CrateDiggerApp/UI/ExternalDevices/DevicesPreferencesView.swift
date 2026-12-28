import CrateDiggerCore
import SwiftUI

/// The saved devices, each with the way to its pages in the main window, where
/// everything about it is set.
struct DevicesPreferencesView: View {
    /// Not observed: it publishes far more than this list needs.
    let model: LibraryViewModel

    @State private var rows: [DevicesListRow] = []

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ForEach(rows, content: row)
                    if rows.isEmpty {
                        Text("No devices yet. Press + below to add an iPod, an SD card or another disk.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Devices")
                } footer: {
                    if !rows.isEmpty {
                        Text("Everything about a device is set on its own pages in the main window. Open leads there, and so does DEVICES in SOURCES.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                AddDeviceMenu(find: model.devicesToAdd, add: model.addDevice) {
                    Image(systemName: "plus")
                        .frame(width: 18, height: 16)
                }
                .buttonStyle(.borderless)
                .help("Add a device")
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: PreferencesStore.deviceProfilesDidChange)) { _ in refresh() }
        // `@Published` tells before the new value is in place.
        .onReceive(model.$mountedDevices.receive(on: DispatchQueue.main)) { _ in refresh() }
        .onReceive(model.devicePages.noted) { refresh() }
    }

    private func row(_ device: DevicesListRow) -> some View {
        HStack(spacing: 12) {
            picture(of: device)
                .frame(width: 34, height: 40)
                .saturation(device.isConnected ? 1 : 0)
                .opacity(device.isConnected ? 1 : 0.55)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .lineLimit(1)
                Text(device.kind)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(device.status)
                .foregroundStyle(device.isConnected ? .primary : .secondary)
            Button("Open") { model.openDevicePage(DevicesListRow.opens, profileID: device.id) }
                .accessibilityLabel("Open \(device.name)")
        }
    }

    @ViewBuilder
    private func picture(of device: DevicesListRow) -> some View {
        if let id = device.pictureID {
            IPodIcon(id: id, height: 40)
        } else {
            Image(systemName: device.symbolName)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.secondary)
        }
    }

    private func refresh() { rows = model.devicesListRows }
}
