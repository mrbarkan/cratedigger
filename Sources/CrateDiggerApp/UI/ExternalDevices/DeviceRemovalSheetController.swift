import AppKit
import CrateDiggerCore
import SwiftUI

/// The question a SYNC asks before it removes anything from a device.
/// Answered exactly once.
@MainActor
final class DeviceRemovalRequest: Identifiable {
    enum Choice {
        /// Nothing at all is synced.
        case cancel
        case syncWithoutRemoving
        case removeAndSync
    }

    nonisolated let id = UUID()
    let deviceName: String
    let isIPod: Bool
    let summary: DeviceKeepSummary
    /// Tracks that wait until check M15 is passed on this device.
    let heldBack: Int
    /// Its window has been put up, so the answer comes from there.
    private(set) var wasShown = false
    private var onChoice: ((Choice) -> Void)?

    init(deviceName: String, isIPod: Bool, summary: DeviceKeepSummary, heldBack: Int, onChoice: @escaping (Choice) -> Void) {
        self.deviceName = deviceName
        self.isIPod = isIPod
        self.summary = summary
        self.heldBack = heldBack
        self.onChoice = onChoice
    }

    /// The first answer counts; a later one (the window going away) is ignored.
    func decide(_ choice: Choice) {
        guard let onChoice else { return }
        self.onChoice = nil
        onChoice(choice)
    }

    func markShown() { wasShown = true }

    /// There was no window to ask in.
    func cancelUnshown(in model: LibraryViewModel) {
        AppLog.ui.error("The removal window could not be shown; the sync is cancelled")
        model.appAlert = .error(
            title: "Nothing was synced to \(deviceName)",
            message: "CrateDigger has to ask before it removes music, and could not show the question. Bring its window forward and press SYNC again.")
        decide(.cancel)
    }
}

/// "Remove 3 albums from IPOD?": every album a SYNC would delete, shown every
/// time. The words and rows are Core's (`DeviceKeepText`, `DeviceKeepSummary`).
final class DeviceRemovalSheetController: ThemedSheetHostingController {
    private let request: DeviceRemovalRequest
    private let maxListHeight: CGFloat
    private var windowClose: NSObjectProtocol?

    init(request: DeviceRemovalRequest, maxListHeight: CGFloat) {
        self.request = request
        self.maxListHeight = maxListHeight
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        setThemedRoot(DeviceRemovalSheetView(request: request, maxListHeight: maxListHeight) { [weak self] choice in
            guard let self else { return }
            // Answered first: dismissing runs viewDidDisappear, whose Cancel
            // must not become the answer.
            request.decide(choice)
            dismiss(nil)
        })
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        if let windowClose { NotificationCenter.default.removeObserver(windowClose) }
        windowClose = nil
        request.decide(.cancel)
    }

    static func present(_ request: DeviceRemovalRequest, model: LibraryViewModel, from host: NSViewController?) {
        guard let host, let window = host.view.window else { return request.cancelUnshown(in: model) }
        request.markShown()
        let sheet = DeviceRemovalSheetController(request: request,
                                                 maxListHeight: DeviceReviewSheetController.maxListHeight(for: window))
        // A sheet waiting behind another one never appears if the window closes first.
        sheet.windowClose = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak request] _ in
            MainActor.assumeIsolated { request?.decide(.cancel) }
        }
        host.presentAsSheet(sheet)
    }
}

struct DeviceRemovalSheetView: View {
    @Environment(\.carbon) private var theme
    @Environment(\.carbonGeometry) private var geometry

    let request: DeviceRemovalRequest
    let maxListHeight: CGFloat
    let onChoice: (DeviceRemovalRequest.Choice) -> Void

    @FocusState private var isCancelFocused: Bool

    private static let rowHeight: CGFloat = 40

    private var summary: DeviceKeepSummary { request.summary }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(DeviceKeepText.question(summary, deviceName: request.deviceName))
                .font(CarbonFont.sans(22, weight: .bold))
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
            Text(DeviceKeepText.listHeading(isIPod: request.isIPod))
                .font(CarbonFont.sans(13))
                .foregroundStyle(theme.ink2)
                .padding(.bottom, 12)

            list
                .padding(.bottom, 14)

            Text(DeviceKeepText.consequence(isIPod: request.isIPod))
                .font(CarbonFont.sans(13, weight: .semibold))
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let note = DeviceKeepText.heldBackNote(request.heldBack, deviceName: request.deviceName,
                                                      isIPod: request.isIPod) {
                Text(note)
                    .font(CarbonFont.sans(11.5))
                    .foregroundStyle(theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }

            buttons
                .padding(.top, 18)
        }
        .padding(20)
        .frame(width: 620)
        .background(theme.chassis)
        .onAppear { isCancelFocused = true }
    }

    // MARK: List

    /// As tall as its rows up to `maxListHeight`, then cut half way through a
    /// row, so that it shows there is more to scroll to.
    private var listHeight: CGFloat {
        let all = CGFloat(summary.removing.count) * Self.rowHeight
        guard all > maxListHeight else { return all }
        return max(1.5, (maxListHeight / Self.rowHeight - 0.5).rounded(.down) + 0.5) * Self.rowHeight
    }

    /// Every album.
    private var list: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(summary.removing) { album in
                        row(album)
                    }
                }
            }
            .frame(height: listHeight)
            HStack {
                Text("IN ALL")
                Spacer(minLength: 8)
                Text(DeviceKeepText.total(summary))
            }
            .font(CarbonFont.mono(9.5, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(theme.ink2)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .overlay(alignment: .top) { Rectangle().fill(theme.hair).frame(height: 1) }
            .accessibilityElement(children: .combine)
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.paper))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.hair.opacity(0.5), lineWidth: 1)
        )
    }

    private func row(_ album: DeviceKeepAlbum) -> some View {
        HStack(spacing: 12) {
            (Text(album.artist).fontWeight(.semibold).foregroundColor(theme.ink)
                + Text("  ·  ").foregroundColor(theme.ink3)
                + Text(album.album).foregroundColor(theme.ink))
                .font(CarbonFont.sans(13))
                .lineLimit(1)
                .truncationMode(.middle)
                .help("\(album.artist) · \(album.album)")
            Spacer(minLength: 8)
            Text(album.countText)
                .font(CarbonFont.mono(10.5))
                .foregroundStyle(theme.ink2)
                .fixedSize()
            Text(album.sizeText)
                .font(CarbonFont.mono(10.5))
                .foregroundStyle(theme.ink2)
                .frame(width: 70, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: Self.rowHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.hair.opacity(0.35)).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    // MARK: Buttons

    /// No key presses the remove button, on purpose: nothing here answers to
    /// Return, Escape is Cancel, and the button never takes the keyboard's
    /// focus. It takes the pointer, or an assistive technology's press.
    private var buttons: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            KeyButton(style: .normal, action: { onChoice(.cancel) }) { Text("CANCEL") }
                .frame(width: 96, height: geometry.keyHeight)
                .keyboardShortcut(.cancelAction)
                .focused($isCancelFocused)
                .accessibilityHint("Nothing is synced.")
            KeyButton(style: .normal, action: { onChoice(.syncWithoutRemoving) }) { Text("SYNC WITHOUT REMOVING") }
                .frame(width: 196, height: geometry.keyHeight)
                .accessibilityHint("Copies what is new and leaves these albums on the device.")
            KeyButton(style: .normal, action: { onChoice(.removeAndSync) }) {
                Text(DeviceKeepText.removeButton(summary).uppercased())
                    .foregroundColor(theme.statusColor(for: .error))
            }
            .frame(width: 232, height: geometry.keyHeight)
            .focusable(false)
            .accessibilityLabel(DeviceKeepText.removeButton(summary))
            .accessibilityHint(DeviceKeepText.consequence(isIPod: request.isIPod))
        }
    }
}
