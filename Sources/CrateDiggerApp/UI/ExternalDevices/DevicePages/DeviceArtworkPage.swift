import CrateDiggerCore
import SwiftUI

/// How covers land on the device and, for one with PodBox, the pictures of its
/// artists.
struct DeviceArtworkPage: View {
    @EnvironmentObject private var pages: DevicePagesModel

    var body: some View {
        if let values = pages.overview, let artwork = values.artwork {
            GeometryReader { room in
                ArtworkPageContent(artwork: artwork, noun: values.profile.kind == .rockboxIPod ? "iPod" : "device",
                                   room: room.size,
                                   boundFor: pages.boundForSpot.flatMap { $0.profileID == values.profile.id ? $0.part : nil },
                                   isUp: { pages.spotIsUp(profileID: values.profile.id) }, press: pages.press)
            }
            // What is opened belongs to one device.
            .id(values.profile.id)
        }
    }
}

private struct ArtworkPageContent: View {
    let artwork: ArtworkPageValues
    let noun: String
    let room: CGSize
    let boundFor: DevicePageSpot.Part?
    let isUp: () -> Void
    let press: (DevicePagePress) -> Void

    private static let messageHeight: CGFloat = 54
    private var isWide: Bool { room.width >= 860 }
    private var height: CGFloat { max(0, room.height - (artwork.message == nil ? 0 : Self.messageHeight)) }
    private func pressPage(_ action: DevicePageAction) { press(.page(action)) }

    var body: some View {
        ScrollViewReader { scroller in page.bringsUp(boundFor, in: scroller, isUp: isUp) }
    }

    private var page: some View {
        VStack(spacing: 0) {
            if let message = artwork.message {
                DeviceMessageBoard(message: message, main: artwork.mainKey, press: pressPage)
                    .padding(.horizontal, DevicePageMetrics.inset)
                    .frame(height: Self.messageHeight, alignment: .bottom)
            }
            DevicePageScroll(height: height) {
                let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 26))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                layout {
                    covers.frame(maxWidth: .infinity, alignment: .leading)
                    right.frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, DevicePageMetrics.inset)
                .padding(.vertical, 18)
            }
        }
    }

    private var covers: some View {
        VStack(alignment: .leading, spacing: 14) {
            FirmwarePartTitle("Album covers", note: artwork.covers.lead, isNoteBelow: true)
            if let path = artwork.stepOnIPod { ArtworkStepBoard(path: path) }
            ArtworkCoversBoard(covers: artwork.covers, pressPage: pressPage) { press(.artwork($0)) }
            if !coverNotes.isEmpty { DeviceNotesBoard(notes: coverNotes) }
            if artwork.pictures != nil { example }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Album covers")
    }

    /// Without PodBox there are no pictures, and the example has the room.
    @ViewBuilder
    private var right: some View {
        if let pictures = artwork.pictures {
            ArtworkPicturesView(pictures: pictures, firstTry: artwork.firstTry, notes: pictureNotes, main: artwork.mainKey,
                                isReasonSaid: artwork.message != nil, pressPage: pressPage) { press(.artwork($0)) }
        } else {
            example
        }
    }

    private var example: some View { ArtworkExampleBoard(rows: artwork.example, noun: noun, isColumn: artwork.pictures == nil) }

    private var coverNotes: [PodBoxNote] {
        artwork.pictures == nil ? artwork.notes : artwork.notes.filter { $0.kind == .embeddedArtOnly }
    }
    private var pictureNotes: [PodBoxNote] { artwork.notes.filter { !coverNotes.contains($0) } }
}
