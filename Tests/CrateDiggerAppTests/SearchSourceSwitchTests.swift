#if canImport(XCTest)
import CrateDiggerCore
import XCTest
@testable import CrateDiggerApp

/// Which source switches carry a live search with them.
///
/// The sidebar counts every crate's matches while you search, so clicking one
/// is navigating *inside* the results and the query has to survive. Everything
/// else is a different library — a disc, a playlist, a phone — where the query
/// you typed about your crates means nothing.
final class SearchSourceSwitchTests: XCTestCase {

    func testTheLocalLibraryIsCrateShaped() {
        XCTAssertTrue(LibrarySource.localAll.isLocalLibrary)
        XCTAssertTrue(LibrarySource.localCrate(name: "Jazz").isLocalLibrary)
        XCTAssertTrue(LibrarySource.prepCrate.isLocalLibrary)
        XCTAssertTrue(LibrarySource.smartCrate(name: "Hi-Res").isLocalLibrary,
                      "its tracks are the local library's, picked by rules")
    }

    func testEverythingElseIsNot() {
        XCTAssertFalse(LibrarySource.remote.isLocalLibrary)
        XCTAssertFalse(LibrarySource.playlist(name: "Party").isLocalLibrary)
        XCTAssertFalse(LibrarySource.cd(volumePath: "/Volumes/CD").isLocalLibrary)
        XCTAssertFalse(LibrarySource.device(volumePath: "/Volumes/IPOD").isLocalLibrary)
        XCTAssertFalse(LibrarySource.offlineDevice(profileID: UUID()).isLocalLibrary)
        XCTAssertFalse(LibrarySource.radio(category: nil).isLocalLibrary)
    }

    /// Crate to crate, crate to All Records, either to the Prep Crate: the same
    /// library, so the query stays.
    func testASwitchInsideTheLocalLibraryKeepsTheQuery() {
        XCTAssertTrue(LibrarySource.localCrate(name: "Jazz")
            .keepsSearch(movingTo: .localCrate(name: "Vinyls")))
        XCTAssertTrue(LibrarySource.localCrate(name: "Jazz").keepsSearch(movingTo: .localAll))
        XCTAssertTrue(LibrarySource.localAll.keepsSearch(movingTo: .prepCrate))
    }

    /// A smart crate is a crate for this purpose: the sidebar counts its
    /// matches too, so arriving there keeps the query.
    func testASmartCrateKeepsTheQueryLikeACrate() {
        let smart = LibrarySource.smartCrate(name: "Hi-Res")
        XCTAssertTrue(LibrarySource.localCrate(name: "Jazz").keepsSearch(movingTo: smart))
        XCTAssertTrue(smart.keepsSearch(movingTo: .localAll))
        XCTAssertTrue(smart.keepsSearch(movingTo: .smartCrate(name: "Unplayed")))
        XCTAssertTrue(LibrarySource.prepCrate.keepsSearch(movingTo: smart))
        XCTAssertFalse(smart.keepsSearch(movingTo: .playlist(name: "Party")))
        XCTAssertFalse(LibrarySource.cd(volumePath: "/Volumes/CD").keepsSearch(movingTo: smart))
    }

    /// Each kind of crate remembers its own browser view, and a smart crate
    /// never shares a key with the ordinary crate of a similar name.
    func testASmartCrateHasItsOwnPersistenceKey() {
        XCTAssertEqual(LibrarySource.smartCrate(name: "Jazz").persistenceKey, "smart:Jazz")
        XCTAssertNotEqual(LibrarySource.smartCrate(name: "Jazz").persistenceKey,
                          LibrarySource.localCrate(name: "Jazz").persistenceKey)
    }

    @MainActor
    func testAQueueFromASmartCrateIsResumable() {
        XCTAssertTrue(LibraryViewModel.isResumable(.smartCrate(name: "Hi-Res")))
    }

    func testLeavingTheLocalLibraryClearsIt() {
        XCTAssertFalse(LibrarySource.localCrate(name: "Jazz")
            .keepsSearch(movingTo: .cd(volumePath: "/Volumes/CD")))
        XCTAssertFalse(LibrarySource.localAll.keepsSearch(movingTo: .playlist(name: "Party")))
        XCTAssertFalse(LibrarySource.radio(category: nil).keepsSearch(movingTo: .localAll),
                       "arriving from somewhere else brings no query worth keeping")
    }
}
#endif
