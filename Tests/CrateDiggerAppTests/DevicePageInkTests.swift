import CrateDiggerCore
import SwiftUI
import XCTest
@testable import CrateDiggerApp

/// Every bundled theme, and the pair the app draws while none is chosen, can be
/// read on the device pages.
@MainActor
final class DevicePageInkTests: XCTestCase {
    private func themes() throws -> [(name: String, theme: CarbonTheme)] {
        let folder = try XCTUnwrap(BuiltInThemeEditing.repositoryThemesDirectory)
        let found = ThemeLoaderService(bundles: [], userThemesDirectoryOverride: folder).discoverThemes().themes
        XCTAssertGreaterThan(found.count, 5)
        return [("none, light", .linen), ("none, dark", .carbon)] + found.flatMap { manifest in
            [ThemeDefinition.BaseAppearance.light, .dark].map { appearance in
                let definition = manifest.definition.resolved(for: appearance)
                return ("\(manifest.id), \(appearance)",
                        CarbonTheme(definition: definition, resolvedBase: appearance == .dark ? .carbon : .linen))
            }
        }
    }

    func testSmallPrintCanBeRead() throws {
        for (name, theme) in try themes() {
            func contrast(_ ink: Color, _ surface: Color) -> Double {
                PaletteColor.contrast(ink.paletteColor, surface.paletteColor)
            }
            let inks = theme.pageInks
            let inUse = Color(palette: inks.inUse.paletteColor.composited(over: theme.paper.paletteColor))
            for (what, ratio) in [("quiet", contrast(inks.quiet, theme.paper)), ("second", contrast(inks.second, theme.paper)), ("unticked", contrast(inks.unticked, theme.paper)),
                                  ("accent", contrast(inks.accent, theme.paper)),
                                  ("quiet, in use", contrast(inks.quiet, inUse)), ("ink, in use", contrast(theme.ink, inUse)),
                                  ("page key", contrast(inks.pageKey, theme.metal)),
                                  ("on the accent", contrast(inks.onAccent, theme.orange))] {
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name): \(what)")
            }
        }
    }

    /// The words on a page's key: its cap is lit from above and in shade below,
    /// and Soft Blocks fills it with a colour of its own.
    func testTheNamesOnThePageKeysCanBeRead() throws {
        for (name, theme) in try themes() {
            let metal = theme.metal.paletteColor
            let caps = [("the cap", metal),
                        ("its lit part", theme.metalHi.opacity(0.2).paletteColor.composited(over: metal)),
                        ("its shade", theme.metalLo.opacity(0.15).paletteColor.composited(over: metal)),
                        ("Soft Blocks", try XCTUnwrap(InterfaceStyleDelivery.softSurfaces(for: .softBlocks, theme: theme)).metal.paletteColor)]
            for (what, cap) in caps {
                for (state, ink) in [("closed", theme.pageInks.pageKey), ("open", theme.pageInks.openPageKey)] {
                    XCTAssertGreaterThanOrEqual(PaletteColor.contrast(ink.paletteColor, cap), 4.5, "\(name): \(state), \(what)")
                }
            }
        }
    }

    func testANameThatIsNotTickedNeverStandsOutMoreThanATickedOne() throws {
        for (name, theme) in try themes() {
            let paper = theme.paper.paletteColor
            XCTAssertLessThan(PaletteColor.contrast(theme.pageInks.unticked.paletteColor, paper),
                              PaletteColor.contrast(theme.ink.paletteColor, paper), name)
        }
    }

    /// The tick, the switch and the choice: their words as small print, their
    /// edges as a part of the picture.
    func testTheControlsCanBeRead() throws {
        for (name, theme) in try themes() {
            func contrast(_ ink: Color, _ surface: Color) -> Double {
                PaletteColor.contrast(ink.paletteColor, surface.paletteColor)
            }
            let inks = theme.pageInks
            for (what, ink, surface) in [("not chosen", inks.onTrack, inks.track), ("chosen", theme.ink, inks.chosen),
                                         ("the tick", inks.onAccent, theme.orange), ("in a field", inks.quiet, theme.paper)] {
                XCTAssertGreaterThanOrEqual(contrast(ink, surface), 4.5, "\(name): \(what)")
            }
            for surface in [theme.paper, Color(palette: theme.well.opacity(theme.isDark ? 0.55 : 0.45).paletteColor.composited(over: theme.paper.paletteColor))] {
                XCTAssertGreaterThanOrEqual(contrast(inks.edge, surface), 3, "\(name): the edge of an empty tick and of a switch that is off")
            }
        }
    }

    func testTheAccentKeepsTheThemesOwnPrintWhereItCanBeRead() {
        var theme = CarbonTheme.linen
        theme.accentInkOverride = Color(hex: 0x2B1006)
        XCTAssertEqual(theme.pageInks.onAccent.themeHexString, "#2B1006")
    }

    func testTheKindsOfSpaceCanBeToldApart() throws {
        for (name, theme) in try themes() {
            let space = theme.pageInks.space
            let kinds: [DeviceSpaceParts.Kind] = [.music, .spokenWord, .videos, .other, .notCounted, .free]
            for (index, kind) in kinds.enumerated() {
                for other in kinds.dropFirst(index + 1) {
                    let distance = try XCTUnwrap(space[kind]).paletteColor.distance(to: try XCTUnwrap(space[other]).paletteColor)
                    XCTAssertGreaterThanOrEqual(distance, 0.08, "\(name): \(kind) and \(other)")
                }
            }
        }
    }
}
