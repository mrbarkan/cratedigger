import XCTest
@testable import CrateDiggerCore

final class RockboxImageTests: XCTestCase {
    /// Sum, model letters, then the code the sum covers.
    static func image(letters: String = "ipvd", number: UInt32 = 5,
                      code: [UInt8] = [0xff, 0xff, 1, 2, 3]) -> Data {
        let sum = code.reduce(number) { $0 &+ UInt32($1) }
        var data = Data()
        Swift.withUnsafeBytes(of: sum.bigEndian) { data.append(contentsOf: $0) }
        return data + Data(letters.utf8) + Data(code)
    }

    func testModels() {
        XCTAssertEqual(RockboxImage.model(forTarget: "ipodvideo")?.letters, "ipvd")
        XCTAssertEqual(RockboxImage.model(forTarget: "ipodvideo")?.number, 5)
        XCTAssertEqual(RockboxImage.model(forTarget: "ipod6g")?.letters, "ip6g")
        XCTAssertEqual(RockboxImage.model(forTarget: "ipod6g")?.number, 71)
        XCTAssertNil(RockboxImage.model(forTarget: "erosqnative"))
    }

    func testAnIntactImage() {
        XCTAssertTrue(RockboxImage.isIntact(Self.image(), target: "ipodvideo"))
        // A slice that does not start at index 0.
        XCTAssertTrue(RockboxImage.isIntact((Data([9]) + Self.image()).dropFirst(), target: "ipodvideo"))
    }

    func testBrokenImages() {
        var changed = Self.image()
        changed[changed.count - 1] ^= 1
        XCTAssertFalse(RockboxImage.isIntact(changed, target: "ipodvideo"))
        XCTAssertFalse(RockboxImage.isIntact(Self.image(letters: "ip6g"), target: "ipodvideo"))
        XCTAssertFalse(RockboxImage.isIntact(Self.image().prefix(7), target: "ipodvideo"))
        XCTAssertFalse(RockboxImage.isIntact(Data(), target: "ipodvideo"))
        XCTAssertFalse(RockboxImage.isIntact(Self.image(), target: "erosqnative"))
    }

    func testCodecHeader() {
        let bytes = Data([0x44, 0x4f, 0x43, 0x52, 0x0f, 0x00, 0x33, 0x00, 0x00, 0x00, 0xe0, 0x03, 0xbc])
        let header = RockboxCodecHeader(bytes)
        XCTAssertEqual(header?.target, 15)
        XCTAssertEqual(header?.apiVersion, 0x33)
        XCTAssertEqual(header?.loadAddress, 0x03e00000)
        XCTAssertNil(RockboxCodecHeader(bytes.prefix(11)))
        XCTAssertNil(RockboxCodecHeader(Data(repeating: 0, count: 12)))
        // An encoder, "RENC", has the same header.
        XCTAssertEqual(RockboxCodecHeader(Data([0x43, 0x4e, 0x45, 0x52]) + bytes.dropFirst(4)), header)
    }
}
