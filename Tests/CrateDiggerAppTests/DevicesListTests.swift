import XCTest
@testable import CrateDiggerApp
@testable import CrateDiggerCore

/// The saved devices in Preferences, and the way from there to their pages.
@MainActor
final class DevicesListTests: XCTestCase {
    private let iPod = ExternalDeviceProfile.rockboxIPod(name: "Daily iPod")
    private let card = ExternalDeviceProfile.sdCard(name: "Car")

    private func seen(_ date: Date?) -> DeviceLastSeen {
        var seen = DeviceLastSeen()
        guard let date else { return seen }
        seen.connected = .init(.init(installs: [], firmware: nil, hasFirmwareCopy: false, situation: .decide(.init(hasLive: true), record: nil), notes: []),
                               at: date, volumeUUID: nil)
        return seen
    }

    func testTheListSaysConnectedOrLastSeen() throws {
        let christmas = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12)))
        let rows = DevicesListRow.rows([iPod, card], connected: [iPod.id]) { _ in self.seen(christmas) }
        XCTAssertEqual(rows.map(\.id), [iPod.id, card.id], "in the order they were saved")
        XCTAssertEqual(rows.map(\.name), ["Daily iPod", "Car"])
        XCTAssertEqual(rows.map(\.kind), ["Rockbox iPod", "SD Card Player"])
        XCTAssertEqual(rows.map(\.status), ["Connected", "Last seen 24 Dec"])
        XCTAssertEqual(rows.map(\.isConnected), [true, false])
        XCTAssertEqual(DevicesListRow.rows([card], connected: []) { _ in self.seen(nil) }.map(\.status), ["Not connected"])
    }

    /// The words are those of the device's own Overview.
    func testTheListSaysWhatTheOverviewSays() {
        for date in [nil, Date(timeIntervalSince1970: 1_700_000_000)] {
            for connected in [true, false] {
                var facts = DeviceOverviewFacts(kind: iPod.kind, deviceName: iPod.name, isConnected: connected,
                                                isMatchedByUUID: true)
                facts.lastSeen = seen(date)
                let row = DevicesListRow.rows([iPod], connected: connected ? [iPod.id] : []) { _ in self.seen(date) }.first
                XCTAssertEqual(row?.status, DeviceGlance(facts).status)
            }
        }
    }

    func testOpenLeadsToOverviewAlsoFromTheCompactPlayer() {
        XCTAssertEqual(DevicesListRow.opens, .overview)
        for layout in PlayerLayout.allCases {
            let away = DevicePageWay(to: iPod.id, layout: layout, chosen: nil, mountedAt: nil)
            XCTAssertEqual(away.unfolds, layout == .compact)
            XCTAssertEqual(away.source, .offlineDevice(profileID: iPod.id))
            let connected = DevicePageWay(to: iPod.id, layout: layout, chosen: card.id, mountedAt: "/Volumes/TWO")
            XCTAssertEqual(connected.unfolds, layout == .compact)
            XCTAssertEqual(connected.source, .device(volumePath: "/Volumes/TWO"))
            XCTAssertNil(DevicePageWay(to: iPod.id, layout: layout, chosen: iPod.id, mountedAt: "/Volumes/TWO").source,
                         "chosen already, so its music is not read again")
        }
    }
}
