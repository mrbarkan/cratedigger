import CrateDiggerCore
import SwiftUI

/// What stays on the device: the ticks on the left and, beside them, what the
/// next Sync does for them, the plays and the playlists.
struct MusicPage: View {
    @EnvironmentObject private var pages: DevicePagesModel

    var body: some View {
        if let values = pages.overview, let music = values.music {
            GeometryReader { room in
                MusicPageContent(music: music, rules: values.profile.podBoxPreferences.keepRules,
                                 noun: values.profile.kind == .rockboxIPod ? "iPod" : "device",
                                 library: pages.musicLists, room: room.size,
                                 boundFor: pages.boundForSpot.flatMap { $0.profileID == values.profile.id ? $0.part : nil },
                                 isUp: { pages.spotIsUp(profileID: values.profile.id) }, press: pages.press)
            }
            // The filter and what is opened belong to one device.
            .id(values.profile.id)
        }
    }
}

private struct MusicPageContent: View {
    let music: MusicPageValues
    let rules: DeviceKeepRules
    let noun: String
    let library: MusicListsModel
    let room: CGSize
    let boundFor: DevicePageSpot.Part?
    let isUp: () -> Void
    let press: (DevicePagePress) -> Void

    private static let top: CGFloat = 18, messageHeight: CGFloat = 54, boardsWidth: CGFloat = 372
    /// The list keeps two readable columns beside the boards.
    private var isWide: Bool { room.width >= 860 }
    private var height: CGFloat { max(0, room.height - (music.message == nil ? 0 : Self.messageHeight)) }
    private func pressPage(_ action: DevicePageAction) { press(.page(action)) }

    /// Tries this page was opened for, though they concern nothing ticked yet.
    @State private var askedFor: Set<DeviceFirstTry> = []
    /// The line about songs that wait was pressed.
    @State private var isBoundForRemoval = false

    var body: some View {
        ScrollViewReader { scroller in
            page.bringsUp(isBoundForRemoval ? .firstTry(.removal) : boundFor, in: scroller) {
                if case .firstTry(let first) = boundFor { askedFor.insert(first) }
                isBoundForRemoval = false
                isUp()
            }
        }
    }

    private var tries: [DeviceTryCard] {
        let asked = music.otherTries.filter { askedFor.contains($0.id) || boundFor == .firstTry($0.id) }
        return DeviceFirstTry.allCases.compactMap { id in (music.tries + asked).first { $0.id == id } }
    }

    private var page: some View {
        VStack(spacing: 0) {
            if let message = music.message {
                DeviceMessageBoard(message: message, main: music.mainKey, press: pressPage)
                    .padding(.horizontal, DevicePageMetrics.inset)
                    .frame(height: Self.messageHeight, alignment: .bottom)
            }
            if isWide {
                HStack(alignment: .top, spacing: 26) {
                    list(height: height - Self.top).padding(.top, Self.top)
                    DevicePageScroll(height: height) { boards.padding(.vertical, Self.top) }.frame(width: Self.boardsWidth)
                }
                .padding(.horizontal, DevicePageMetrics.inset)
            } else {
                DevicePageScroll(height: height) {
                    VStack(alignment: .leading, spacing: 20) {
                        list(height: max(260, height * 0.72))
                        boards
                    }
                    .padding(.horizontal, DevicePageMetrics.inset)
                    .padding(.vertical, Self.top)
                }
            }
        }
    }

    private func list(height: CGFloat) -> some View {
        MusicKeepList(library: library, rules: rules, noun: noun, isLocked: music.isLocked, height: height, press: press)
    }

    private var boards: some View {
        let isReasonSaid = music.message != nil, arePlaysWaiting = music.mainKey == .importPlays
        return VStack(alignment: .leading, spacing: 14) {
            if !music.nextSync.isEmpty {
                MusicNextSyncBoard(next: music.nextSync, main: music.mainKey, press: pressPage) { isBoundForRemoval = true }
            }
            // On the first screen, as they are what waits.
            if arePlaysWaiting { plays(isReasonSaid) }
            ForEach(tries.filter { !$0.isPassed }) { card in
                DeviceTryCardView(card: card, main: music.mainKey, isReasonSaid: isReasonSaid, press: pressPage)
                    .id(DevicePageSpot.Part.firstTry(card.id))
            }
            if !arePlaysWaiting { plays(isReasonSaid) }
            if let playlists = music.playlists {
                MusicPlaylistsBoard(playlists: playlists, main: music.mainKey, isReasonSaid: isReasonSaid, press: pressPage)
            }
            if !music.notes.isEmpty { DeviceNotesBoard(notes: music.notes) }
            ForEach(tries.filter(\.isPassed)) { card in
                DeviceTryCardView(card: card, main: nil, isReasonSaid: isReasonSaid, press: pressPage)
                    .id(DevicePageSpot.Part.firstTry(card.id))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sync, plays and playlists")
    }

    @ViewBuilder
    private func plays(_ isReasonSaid: Bool) -> some View {
        if let plays = music.plays {
            MusicPlaysBoard(plays: plays, main: music.mainKey, isReasonSaid: isReasonSaid, press: press)
        }
    }
}
