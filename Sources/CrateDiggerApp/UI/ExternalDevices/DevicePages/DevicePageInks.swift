import CrateDiggerCore
import SwiftUI

/// The small print and marks of the device pages, worked out from the theme so
/// that they can be read in each of them.
struct DevicePageInks {
    /// `ink3` for words that have to be read.
    let quiet: Color
    /// `ink2`, likewise.
    let second: Color
    /// The name of what is not ticked: the ink of the ticked ones, fainter.
    /// `ink2` is a bright colour in some themes and would stand out more.
    let unticked: Color
    /// The accent for small symbols and words.
    let accent: Color
    /// On the key of a page that is not open, and of the one that is.
    let pageKey, openPageKey: Color
    /// On a key lit in the accent.
    let onAccent: Color
    /// Behind what is said of the firmware in use.
    let inUse: Color
    /// The groove of a choice, the words in it, and the key on the chosen one.
    let track, onTrack, chosen: Color
    /// Around an empty tick and a switch that is off.
    let edge: Color
    /// How the device's space is used.
    let space: [DeviceSpaceParts.Kind: Color]

    init(_ theme: CarbonTheme) {
        let paper = theme.paper.paletteColor, ink = theme.ink.paletteColor
        inUse = theme.cyan.opacity(0.12)
        // A page, a card on it and the bar under it.
        let surfaces = [theme.paper, theme.paper2].map(\.paletteColor)
            + [theme.well.opacity(theme.isDark ? 0.55 : 0.45), .black.opacity(theme.isDark ? 0.28 : 0.035)]
            .map { $0.paletteColor.composited(over: paper) } + [inUse.paletteColor.composited(over: paper)]
        quiet = Color(palette: ReadableInk.settled(theme.ink3.paletteColor, toward: ink, on: surfaces))
        second = Color(palette: ReadableInk.settled(theme.ink2.paletteColor, toward: ink, on: surfaces))
        unticked = Color(palette: ReadableInk.settled(theme.ink.opacity(0.75).paletteColor.composited(over: paper),
                                                      toward: ink, on: surfaces))
        let accents = [theme.orange, theme.orangeLo, theme.orangeHi].map(\.paletteColor)
        accent = Color(palette: ReadableInk.settled(ReadableInk.clearest(of: accents, on: surfaces), toward: ink, on: surfaces))
        // A cap is lit from above and in shade below, and Soft Blocks fills it
        // with a colour of its own.
        let metal = theme.metal.paletteColor
        let caps = [metal, theme.metalHi.opacity(0.2).paletteColor.composited(over: metal),
                    theme.metalLo.opacity(0.15).paletteColor.composited(over: metal)]
            + [InterfaceStyleDelivery.softSurfaces(for: .softBlocks, theme: theme)?.metal.paletteColor].compactMap { $0 }
        let print = theme.keyPrint(theme.ink).paletteColor
        let strongest = ReadableInk.clearest(of: [PaletteColor(r: 0, g: 0, b: 0), PaletteColor(r: 1, g: 1, b: 1)], on: caps)
        // A little more than asked for, as thin letters come out paler.
        let open = ReadableInk.settled(print, toward: strongest, on: caps, minimum: 4.8)
        openPageKey = Color(palette: open)
        pageKey = Color(palette: ReadableInk.settled(theme.keyPrint(theme.ink3).paletteColor, toward: open, on: caps, minimum: 4.8))
        onAccent = Color(palette: ReadableInk.first(
            of: [theme.accentInk, theme.ink, theme.paper, .black, .white].map(\.paletteColor), on: theme.orange.paletteColor))

        track = theme.wellDeep
        onTrack = Color(palette: ReadableInk.settled(theme.ink3.paletteColor, toward: ink, on: [track.paletteColor]))
        let raised = theme.isDark ? theme.metal : theme.paper
        chosen = PaletteColor.contrast(ink, raised.paletteColor) >= ReadableInk.minimum ? raised : theme.paper
        edge = Color(palette: ReadableInk.settled(theme.ink4.paletteColor, toward: ink, on: surfaces, minimum: 3))

        let free = theme.ink.opacity(theme.isDark ? 0.16 : 0.12).paletteColor.composited(over: paper)
        let kinds: [DeviceSpaceParts.Kind] = [.music, .spokenWord, .videos, .other, .notCounted]
        let marks = [theme.orange, theme.cyan, theme.indigo, theme.sun, theme.ink4].map(\.paletteColor)
        var space = Dictionary(uniqueKeysWithValues: zip(kinds, ReadableInk.apart(marks, on: free, ink: ink)
            .map(Color.init(palette:))))
        space[.used] = theme.orange
        space[.free] = Color(palette: free)
        self.space = space
    }
}

extension CarbonTheme {
    /// Worked out once for each theme.
    @MainActor var pageInks: DevicePageInks {
        if let last = Self.lastPageInks, last.theme == self { return last.inks }
        let inks = DevicePageInks(self)
        Self.lastPageInks = (self, inks)
        return inks
    }

    @MainActor private static var lastPageInks: (theme: CarbonTheme, inks: DevicePageInks)?
}
