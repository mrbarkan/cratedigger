#if canImport(XCTest)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import CrateDiggerCore

final class AlbumFolderCoverTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AlbumFolderCover-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func jpeg(_ edge: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: edge, height: edge, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func put(_ data: Data, _ name: String) throws {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    /// Stands in for the Trash, keeping what was moved.
    private var trashed: [String: Data] = [:]

    private func write(_ edge: Int, albumLongEdge: Int? = nil,
                       onlyWhereNone: Bool = false) throws -> AlbumFolderCover.WriteResult {
        try AlbumFolderCover.write(
            try jpeg(edge), longEdge: edge, into: folder,
            albumLongEdge: albumLongEdge, onlyWhereNone: onlyWhereNone,
            moveToTrash: { url in
                self.trashed[url.lastPathComponent] = try Data(contentsOf: url)
                try FileManager.default.removeItem(at: url)
            })
    }

    private func longEdge(_ name: String) -> Int? {
        ArtworkQuality.pixelSize(ofImageAt: folder.appendingPathComponent(name))?.longEdge
    }

    func testMeasuresEveryCoverNameAndSubfolder() throws {
        try put(try jpeg(100), "cover.jpg")
        try put(try jpeg(300), "Folder.PNG")
        try put(try jpeg(700), "Artwork/front.jpeg")

        let found = AlbumFolderCover.existing(in: folder)

        XCTAssertEqual(found.longEdge, 700)
        XCTAssertFalse(found.hasUnreadable)
    }

    func testOtherPicturesDoNotCount() throws {
        try put(try jpeg(900), "back.jpg")

        XCTAssertTrue(AlbumFolderCover.existing(in: folder).isEmpty)
    }

    func testAnUnreadableFolderCountsAsHavingAPicture() {
        let found = AlbumFolderCover.existing(in: folder.appendingPathComponent("gone"))

        XCTAssertTrue(found.hasUnreadable)
    }

    func testAddsACoverWhereThereIsNone() throws {
        XCTAssertEqual(try write(600), .added)
        XCTAssertEqual(longEdge("cover.jpg"), 600)
        XCTAssertTrue(trashed.isEmpty)
    }

    func testKeepsALargerCover() throws {
        try put(try jpeg(900), "cover.jpg")

        XCTAssertEqual(try write(600), .kept)
        XCTAssertEqual(longEdge("cover.jpg"), 900)
    }

    func testKeepsTheCoverWhenAnotherFolderPictureIsLarger() throws {
        try put(try jpeg(200), "cover.jpg")
        try put(try jpeg(900), "folder.jpg")

        XCTAssertEqual(try write(600), .kept)
        XCTAssertEqual(longEdge("cover.jpg"), 200)
    }

    func testNeverGoesBelowTheAlbumsOwnArt() throws {
        XCTAssertEqual(try write(400, albumLongEdge: 480), .kept)
        XCTAssertNil(longEdge("cover.jpg"))
    }

    func testMovesAReplacedCoverToTheTrash() throws {
        let original = try jpeg(200)
        try put(original, "Cover.jpg")

        XCTAssertEqual(try write(600), .replaced)
        XCTAssertEqual(longEdge("cover.jpg"), 600)
        XCTAssertEqual(trashed["Cover.jpg"], original)
    }

    func testLeavesAnUnreadableCoverAlone() throws {
        try put(Data("not a picture".utf8), "cover.jpg")

        XCTAssertEqual(try write(600), .kept)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("cover.jpg")),
                       Data("not a picture".utf8))
        XCTAssertTrue(trashed.isEmpty)
    }

    func testWritesNothingWhenTheOldCoverCannotBeMovedAway() throws {
        try put(try jpeg(200), "cover.jpg")

        XCTAssertThrowsError(try AlbumFolderCover.write(
            try jpeg(600), longEdge: 600, into: folder, albumLongEdge: nil, onlyWhereNone: false,
            moveToTrash: { _ in throw CocoaError(.fileWriteNoPermission) }))
        XCTAssertEqual(longEdge("cover.jpg"), 200)
    }

    func testOnlyWhereNoneLeavesAnySmallPicture() throws {
        try put(try jpeg(100), "folder.jpg")

        XCTAssertEqual(try write(600, onlyWhereNone: true), .kept)
        XCTAssertNil(longEdge("cover.jpg"))
    }

    // MARK: - Which albums may be given a folder cover

    private func track(_ path: String, artist: String, album: String) -> LoadedTrack {
        LoadedTrack(
            track: AudioTrack(fileURL: URL(fileURLWithPath: path), title: "t",
                              artist: artist, album: album),
            metadata: ConversionMetadata(artist: artist, album: album))
    }

    func testAFolderOfSeveralAlbumsIsShared() {
        let shared = AlbumFolderCover.sharedFolders(in: [
            track("/m/Singles/a.mp3", artist: "A", album: "One"),
            track("/m/Singles/b.mp3", artist: "B", album: "Two"),
            track("/m/Kind of Blue/1.mp3", artist: "Miles", album: "Kind of Blue"),
            track("/m/Kind of Blue/2.mp3", artist: "Miles", album: "Kind of Blue")
        ])

        XCTAssertEqual(shared, ["/m/Singles"])
    }

    func testDiscSuffixesInOneFolderAreOneAlbum() {
        let shared = AlbumFolderCover.sharedFolders(in: [
            track("/m/Wall/1.mp3", artist: "Pink Floyd", album: "The Wall (Disc 1)"),
            track("/m/Wall/2.mp3", artist: "Pink Floyd", album: "The Wall (Disc 2)")
        ])

        XCTAssertEqual(shared, [])
    }

    func testPlaceholderNamesAreNotSearchable() {
        XCTAssertTrue(AlbumFolderCover.isPlaceholder(artist: "Unknown Artist", album: "Blue"))
        XCTAssertTrue(AlbumFolderCover.isPlaceholder(artist: "Miles", album: "Unknown Album"))
        XCTAssertTrue(AlbumFolderCover.isPlaceholder(artist: "Miles", album: " "))
        XCTAssertFalse(AlbumFolderCover.isPlaceholder(artist: "Miles", album: "Kind of Blue"))
    }

    // MARK: - Unattended title match

    func testAcceptsTheSameAlbumUnderStoreDecoration() {
        XCTAssertTrue(RemoteArtworkService.isSameAlbumTitle("OK Computer (Collector's Edition)", "OK Computer"))
        XCTAssertTrue(RemoteArtworkService.isSameAlbumTitle("Teardrop - Single", "Teardrop"))
        XCTAssertTrue(RemoteArtworkService.isSameAlbumTitle("Blue Lines", "Blue Lines [2012 Mix/Master]"))
        XCTAssertTrue(RemoteArtworkService.isSameAlbumTitle("Sigur Rós", "Sigur Ros"))
    }

    func testRefusesTheSameTitleByAnotherArtist() {
        XCTAssertFalse(RemoteArtworkService.isSameArtist("Air Supply", "Air"))
        XCTAssertTrue(RemoteArtworkService.isSameArtist("The Beatles", "Beatles"))
        XCTAssertTrue(RemoteArtworkService.isSameArtist("Sigur Rós", "Sigur Ros"))
        XCTAssertTrue(RemoteArtworkService.isSameArtist("Aphex Twin", "Various Artists"))
    }

    func testRefusesAnotherAlbum() {
        XCTAssertFalse(RemoteArtworkService.isSameAlbumTitle("Protection", "Mezzanine"))
        XCTAssertFalse(RemoteArtworkService.isSameAlbumTitle("Kid B", "Kid A"))
        XCTAssertFalse(RemoteArtworkService.isSameAlbumTitle("Greatest Hits Vol. 2", "Greatest Hits Vol. 1"))
    }
}
#endif
