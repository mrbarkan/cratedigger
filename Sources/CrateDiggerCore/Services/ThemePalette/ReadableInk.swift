import Foundation

/// Picks colours that can be told from what is under and beside them, by
/// measured contrast and not by whether a theme is light or dark. For print a
/// theme names no colour of its own for.
public enum ReadableInk {
    /// WCAG 2 AA for small text.
    public static let minimum = 4.5

    /// The first of `inks` that can be read on `fill`, else the clearest.
    public static func first(of inks: [PaletteColor], on fill: PaletteColor) -> PaletteColor {
        inks.first { PaletteColor.contrast($0, fill) >= minimum } ?? clearest(of: inks, on: [fill])
    }

    public static func clearest(of inks: [PaletteColor], on surfaces: [PaletteColor]) -> PaletteColor {
        inks.max { worst($0, on: surfaces) < worst($1, on: surfaces) } ?? PaletteColor(r: 0, g: 0, b: 0)
    }

    /// `color` itself when it can be read on every surface, else mixed with
    /// `ink` just far enough. Three to one is enough for an edge.
    public static func settled(_ color: PaletteColor, toward ink: PaletteColor, on surfaces: [PaletteColor],
                               minimum: Double = minimum) -> PaletteColor {
        mixes(color, with: ink).first { worst($0, on: surfaces) >= minimum } ?? ink
    }

    /// Colours that stand beside each other in a bar on `surface`: the first
    /// ones keep theirs, and one that is hard to tell from an earlier one or
    /// from the surface is mixed with `ink` or `paper`.
    public static func apart(_ colors: [PaletteColor], on surface: PaletteColor, ink: PaletteColor) -> [PaletteColor] {
        // On black the ratio makes dark colours out to be clearer than they are.
        let minimum = surface.relativeLuminance < 0.18 ? 2.5 : 1.5
        var kept: [PaletteColor] = []
        for color in colors {
            func isClear(_ candidate: PaletteColor) -> Bool {
                PaletteColor.contrast(candidate, surface) >= minimum
                    && kept.allSatisfy { candidate.distance(to: $0) >= 0.12 }
            }
            let ways = zip(mixes(color, with: ink), mixes(color, with: surface)).flatMap { [$0, $1] }
            kept.append(ways.first(where: isClear) ?? color)
        }
        return kept
    }

    private static func worst(_ ink: PaletteColor, on surfaces: [PaletteColor]) -> Double {
        surfaces.map { PaletteColor.contrast(ink, $0) }.min() ?? .infinity
    }

    private static func mixes(_ color: PaletteColor, with other: PaletteColor) -> [PaletteColor] {
        stride(from: 0.0, through: 1, by: 0.05).map { amount in
            PaletteColor(r: color.r + (other.r - color.r) * amount, g: color.g + (other.g - color.g) * amount,
                         b: color.b + (other.b - color.b) * amount)
        }
    }
}
