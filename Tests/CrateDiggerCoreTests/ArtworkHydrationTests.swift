#if canImport(XCTest)
import AppKit
import Foundation
import XCTest
@testable import CrateDiggerCore

final class ArtworkHydrationTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func asset(hash: String, data: Data) -> ArtworkAsset {
        ArtworkAsset(
            source: .embedded,
            hash: hash,
            dimensions: ArtworkDimensions(width: 10, height: 10),
            data: data
        )
    }

    private func imageData(width: Int, height: Int) throws -> Data {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.systemGreen.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSColor.systemRed.setFill()
        NSRect(x: 0, y: 0, width: width / 2, height: height / 2).fill()
        image.unlockFocus()
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        return try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [.compressionFactor: 1.0]))
    }

    /// A track file URL inside `directory` — the file itself need not exist
    /// unless the test is exercising folder-cover resolution.
    private func trackURL(_ name: String = "01 Track.flac") -> URL {
        directory.appendingPathComponent(name)
    }

    func testHydratedRefillsEmptyDataFromCacheByHash() async throws {
        // Mirrors the .cdlib round-trip: the asset keeps its hash but loses its
        // bytes; hydration must find them again.
        //
        // The bytes are a real cover in the album folder, not four invented
        // ones, because `ingest` fills an NSCache — which the system evicts
        // whenever it likes, that being the whole reason ~96 MB of covers live
        // in one. With the cover on disk, both routes hydration documents (the
        // cache, or re-reading the source) return the same bytes, instead of
        // this passing only while the cache happens to be warm.
        let service = ArtworkService()
        let cover = try imageData(width: 64, height: 64)
        try cover.write(to: directory.appendingPathComponent("cover.jpg"))
        service.ingest(asset(hash: "cover-hash", data: cover))

        let stripped = asset(hash: "cover-hash", data: Data())
        let hydrated = await service.hydrated(stripped, trackURL: trackURL())
        XCTAssertEqual(hydrated.data, cover)
    }

    /// Regression: every track carries its cover's full-resolution bytes, and an
    /// album's tracks all resolve the *same* cover. Reading those bytes back
    /// through the `as Data?` NSData bridge silently copied the whole JPEG each
    /// time, so memory scaled with tracks instead of covers — a 644-track scan
    /// retained 299 MB of art for 41 distinct images. Same hash, same buffer.
    func testCachedCoverBytesAreSharedNotCopiedPerTrack() async throws {
        func address(_ data: Data) -> UInt {
            data.withUnsafeBytes { UInt(bitPattern: $0.baseAddress) }
        }

        let service = ArtworkService()
        let cover = try imageData(width: 600, height: 600)
        // On disk as well as ingested, so an evicted cache still gives bytes.
        try cover.write(to: directory.appendingPathComponent("cover.jpg"))

        // The system may empty the NSCache between the two reads, and the second
        // then rightly reads the file again into a new buffer. Copying per track
        // would fail every attempt; an eviction does not.
        var isShared = false
        for _ in 0..<10 where !isShared {
            service.ingest(asset(hash: "album-cover", data: cover))
            // Two tracks of the same album, each rehydrating the shared cover.
            let first = await service.hydrated(asset(hash: "album-cover", data: Data()), trackURL: trackURL("01.flac"))
            let second = await service.hydrated(asset(hash: "album-cover", data: Data()), trackURL: trackURL("02.flac"))
            XCTAssertEqual(first.data, cover)
            isShared = address(first.data) == address(second.data)
        }
        XCTAssertTrue(
            isShared,
            "each track got its own copy of the cover: memory would scale with tracks, not covers"
        )
    }

    /// The eviction case, made deterministic: nothing is ever ingested, so the
    /// in-memory cache is as empty as the system can leave it. Hydration must
    /// still produce bytes — the flake this pins was a whole family of artwork
    /// tests asserting that an NSCache had held on to what they put in it.
    func testHydratedFallsBackToTheSourceWhenTheCacheHasNothing() async throws {
        let service = ArtworkService()
        let cover = try imageData(width: 64, height: 64)
        try cover.write(to: directory.appendingPathComponent("cover.jpg"))

        let stripped = asset(hash: "never-ingested", data: Data())
        let hydrated = await service.hydrated(stripped, trackURL: trackURL())
        XCTAssertEqual(hydrated.data, cover, "hydration must not depend on the cache holding the bytes")
    }

    func testHydratedLeavesPresentDataUntouched() async {
        let service = ArtworkService()
        let present = asset(hash: "h", data: Data([1, 2, 3]))
        let hydrated = await service.hydrated(present, trackURL: trackURL())
        XCTAssertEqual(hydrated.data, Data([1, 2, 3]))
    }

    func testHydratedReturnsEmptyWhenNothingResolves() async {
        let service = ArtworkService()
        let unknown = asset(hash: "not-cached", data: Data())
        let hydrated = await service.hydrated(unknown, trackURL: trackURL())
        XCTAssertTrue(hydrated.data.isEmpty)
    }

    /// The whole point of the 1.1.0 cache change: the disk store holds
    /// thumbnails, so hydration must go back to the SOURCE for full-resolution
    /// bytes rather than handing a 512px thumbnail to the re-embedder.
    func testHydratedReadsFullResolutionFromSourceNotTheThumbnailStore() async throws {
        let store = ArtworkStore(directory: directory.appendingPathComponent("Thumbnails"))
        let service = ArtworkService(store: store)

        let full = try imageData(width: 1400, height: 1400)
        let hash = "folder-cover"
        // The album folder carries the canonical cover…
        try full.write(to: directory.appendingPathComponent("cover.jpg"))
        // …while the disk cache only ever saw a thumbnail of it.
        store.put(full, for: hash)
        let cachedThumbnail = try XCTUnwrap(store.data(for: hash))
        XCTAssertLessThan(cachedThumbnail.count, full.count, "precondition: the store holds a thumbnail")

        let stripped = ArtworkAsset(
            source: .folderImage,
            hash: hash,
            dimensions: ArtworkDimensions(width: 1400, height: 1400),
            data: Data()
        )
        let hydrated = await service.hydrated(stripped, trackURL: trackURL())

        XCTAssertEqual(hydrated.data, full, "hydration must return the source bytes, not the cached thumbnail")
        // Full resolution, i.e. well past what the thumbnail cache would hold.
        // (Compared against the source's own pixel width rather than a literal:
        // NSImage renders at the display's backing scale, so a "1400pt" canvas
        // is 2800px on a Retina Mac.)
        let hydratedRep = try XCTUnwrap(NSImage(data: hydrated.data)?.representations.first)
        let sourceRep = try XCTUnwrap(NSImage(data: full)?.representations.first)
        XCTAssertEqual(hydratedRep.pixelsWide, sourceRep.pixelsWide)
        XCTAssertGreaterThan(hydratedRep.pixelsWide, ArtworkThumbnail.maxPixel)
    }
}
#endif
