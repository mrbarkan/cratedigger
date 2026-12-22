import XCTest
@testable import CrateDiggerCore

final class FolderContainmentTests: XCTestCase {

    private let music = URL(fileURLWithPath: "/Volumes/X/Music", isDirectory: true)

    private func url(_ path: String) -> URL { URL(fileURLWithPath: path) }

    func testContainsFilesAtAnyDepthAndTheFolderItself() {
        XCTAssertTrue(FolderContainment.contains(url("/Volumes/X/Music/a.flac"), in: music))
        XCTAssertTrue(FolderContainment.contains(url("/Volumes/X/Music/Artist/Album/a.flac"), in: music))
        XCTAssertTrue(FolderContainment.contains(url("/Volumes/X/Music"), in: music))
    }

    func testSiblingSharingAPrefixIsOutside() {
        XCTAssertFalse(FolderContainment.contains(url("/Volumes/X/Music Old/a.flac"), in: music))
        XCTAssertFalse(FolderContainment.contains(url("/Volumes/X/a.flac"), in: music))
    }

    func testDotDotIsResolvedBeforeComparing() {
        XCTAssertFalse(FolderContainment.contains(url("/Volumes/X/Music/../Other/a.flac"), in: music))
    }

    func testLeftOutsideNamesOnlyUnmovedTracksOutsideTheFolder() {
        func track(_ path: String) -> LoadedTrack {
            let audio = AudioTrack(fileURL: url(path), title: "t")
            return LoadedTrack(track: audio, metadata: ConversionMetadata())
        }
        let moved = track("/Volumes/X/Downloads/a.flac")
        let failed = track("/Volumes/X/Downloads/b.flac")
        let alreadyInside = track("/Volumes/X/Music/c.flac")
        let organized = [
            LoadedTrack(track: moved.track.withFileURL(url("/Volumes/X/Music/a.flac")), metadata: moved.metadata),
            failed,
            alreadyInside
        ]

        let left = FolderContainment.leftOutside([moved, failed, alreadyInside], after: organized, into: music)

        XCTAssertEqual(left, [failed.track.id])
    }
}
