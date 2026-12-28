import SwiftUI
import XCTest
@testable import CrateDiggerApp

/// The glass is dark in every appearance of the window around it.
@MainActor
final class OLEDTickerInkTests: XCTestCase {

    /// How bright the brightest part of the line's own text is, 0 to 1.
    private func brightness(_ path: AttributedString, in scheme: ColorScheme) throws -> Double {
        let renderer = ImageRenderer(content: DSPTicker(prefix: "", path: path)
            .frame(width: 260, height: 20)
            .background(.black)
            .environment(\.colorScheme, scheme))
        renderer.scale = 2
        let picture = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        var brightest = 0.0
        for x in 0 ..< picture.pixelsWide {
            for y in 0 ..< picture.pixelsHigh {
                let color = picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                brightest = max(brightest, Double(color?.brightnessComponent ?? 0))
            }
        }
        return brightest
    }

    /// A line without a colour of its own took that of the window: almost
    /// black on black in the light appearance.
    func testALineWithoutAColourIsReadableInBothAppearances() throws {
        let line = AttributedString("FIRMWARE NOT FINISHED")
        for scheme in [ColorScheme.light, .dark] {
            XCTAssertGreaterThan(try brightness(line, in: scheme), 0.6, "\(scheme)")
        }
    }

    func testAPartWithItsOwnColourKeepsIt() throws {
        var key = AttributedString("SEE")
        key.foregroundColor = Color(red: 0.3, green: 0, blue: 0)
        XCTAssertLessThan(try brightness(key, in: .light), 0.4)
    }
}
