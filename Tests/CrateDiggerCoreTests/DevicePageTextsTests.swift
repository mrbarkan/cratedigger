import XCTest

/// The settings of a device are on its pages, so no text may send the owner to
/// a place in Preferences, or name a check as the developers do.
final class DevicePageTextsTests: XCTestCase {
    /// What no text may say. The checks' names stay in saved preferences and in
    /// code, where they stand alone between quotes.
    private static let gone = [
        #"Preferences\s*(▸|>)\s*Devices"#, #"[Mm]ounted (device )?root"#, #"under Device\b"#, #"[Pp]ress Save\b"#,
        #"Verified on this"#, #"(?<!")\bM(5|7|15|16a)\b|\bM(5|7|15|16a)\b(?!")"#,
    ]
    /// An artist's page is still saved with Save.
    private static let saves: Set<String> = ["EditArtistSheetController.swift"]

    func testNoTextLeadsToTheOldTab() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        var read = 0, found: [String] = []
        for target in ["CrateDiggerCore", "CrateDiggerApp"] {
            let files = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(target),
                                                                     includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                read += 1
                for (number, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                    let code = Self.withoutComment(line)
                    for phrase in Self.gone where code.range(of: phrase, options: .regularExpression) != nil {
                        if phrase.contains("Save"), Self.saves.contains(file.lastPathComponent) { continue }
                        found.append("\(file.lastPathComponent):\(number + 1) \(code.trimmingCharacters(in: .whitespaces))")
                    }
                }
            }
        }
        XCTAssertGreaterThan(read, 400, "the sources were not found")
        XCTAssertEqual(found, [], found.joined(separator: "\n"))
    }

    func testACommentIsNoText() {
        XCTAssertEqual(Self.withoutComment("    /// Preferences ▸ Devices"), "")
        XCTAssertEqual(Self.withoutComment("let a = 1 // M5"), "let a = 1 ")
        XCTAssertEqual(Self.withoutComment(#"open("https://example.com")"#), #"open("https://example.com")"#)
    }

    private static func withoutComment(_ line: String) -> String {
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { return "" }
        guard let comment = line.range(of: #"(?<=\s)//"#, options: .regularExpression) else { return line }
        return String(line[..<comment.lowerBound])
    }
}
