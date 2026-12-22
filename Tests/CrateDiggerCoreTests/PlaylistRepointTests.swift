#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

final class PlaylistRepointTests: XCTestCase {
    private func withPlaylists(_ files: [String: String],
                               _ body: (PlaylistService, URL) throws -> Void) throws {
        try withTemporaryDirectory(prefix: "PlaylistRepointTests") { directory in
            for (name, content) in files {
                try content.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
            try body(PlaylistService(directory: directory), directory)
        }
    }

    private func read(_ name: String, in directory: URL) throws -> String {
        try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
    }

    func testAnM3U8KeepsItsNameOrderAndExtinfLines() throws {
        let content = "#EXTM3U\n#EXTINF:100,One\n/m/a.flac\n#EXTINF:200,Two\n/m/b.flac\n"
        try withPlaylists(["Mix.m3u8": content]) { service, directory in
            XCTAssertEqual(service.repointTracks(["/m/a.flac": "/n/a.flac"]), [])
            XCTAssertEqual(try read("Mix.m3u8", in: directory),
                           "#EXTM3U\n#EXTINF:100,One\n/n/a.flac\n#EXTINF:200,Two\n/m/b.flac\n")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["Mix.m3u8"])
        }
    }

    func testAPlaylistThatNamesNoMovedFileIsNotRewritten() throws {
        try withPlaylists(["Other.m3u": "#EXTM3U\r\n/m/z.flac\r\n"]) { service, directory in
            let file = directory.appendingPathComponent("Other.m3u")
            let before = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
            XCTAssertEqual(service.repointTracks(["/m/a.flac": "/n/a.flac"]), [])
            // An atomic write would have given the file a new inode.
            let after = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
            XCTAssertEqual(before, after)
        }
    }

    func testCRLFLineEndingsAndFileURLEntriesSurvive() throws {
        try withPlaylists(["Win.m3u": "#EXTM3U\r\nfile:///m/a%20b.flac\r\n/m/c.flac\r\n"]) { service, directory in
            XCTAssertEqual(service.repointTracks(["/m/a b.flac": "/n/a b.flac"]), [])
            XCTAssertEqual(try read("Win.m3u", in: directory), "#EXTM3U\r\n/n/a b.flac\r\n/m/c.flac\r\n")
        }
    }

    /// Trashing a duplicate maps it onto the copy that stays, which the
    /// playlist already lists.
    func testTwoSongsCollapsingOntoOneAreListedOnce() throws {
        let content = "#EXTM3U\n#EXTINF:1,Copy\n/m/copy.flac\n/m/c.flac\n#EXTINF:1,Kept\n/m/kept.flac\n"
        try withPlaylists(["Mix.m3u": content]) { service, directory in
            XCTAssertEqual(service.repointTracks(["/m/copy.flac": "/m/kept.flac"]), [])
            XCTAssertEqual(try read("Mix.m3u", in: directory),
                           "#EXTM3U\n#EXTINF:1,Copy\n/m/kept.flac\n/m/c.flac\n")
        }
    }

    func testASongListedTwiceOnPurposeStaysListedTwice() throws {
        try withPlaylists(["Mix.m3u": "#EXTM3U\n/m/a.flac\n/m/b.flac\n/m/a.flac"]) { service, directory in
            XCTAssertEqual(service.repointTracks(["/m/a.flac": "/n/a.flac"]), [])
            XCTAssertEqual(try read("Mix.m3u", in: directory), "#EXTM3U\n/n/a.flac\n/m/b.flac\n/n/a.flac")
        }
    }

    func testAPlaylistThatCannotBeWrittenIsNamed() throws {
        try withPlaylists(["Locked.m3u": "/m/a.flac\n"]) { service, directory in
            let fm = FileManager.default
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
            XCTAssertEqual(service.repointTracks(["/m/a.flac": "/n/a.flac"]), ["Locked"])
        }
    }
}
#endif
