import Foundation
import XCTest
@testable import MiPodsCore

final class RedmiBuds4ProAdvertisementTests: XCTestCase {
    // Observed frame with the two earbud addresses replaced by test values.
    private let leftCharging: [UInt8] = [
        0x8F, 0x03, 0x16, 0x01, 0x10, 0x82, 0x4E, 0xCE, 0x4F, 0x63,
        0x0C, 0x97, 0xB9, 0x23, 0x02, 0x45, 0x89, 0xAB, 0x67,
        0x58, 0x23, 0x02, 0x45, 0x98, 0xBA, 0x76, 0x5A, 0x4D,
        0x08, 0x03, 0x02, 0xEA, 0x0E, 0x89, 0xAB, 0x67, 0x45, 0x08,
    ]

    func testSeparateBatteryReadingsAndChargingFlag() throws {
        let reading = try XCTUnwrap(RedmiBuds4ProAdvertisement(Data(leftCharging)))
        XCTAssertEqual(reading.addresses, ["02-23-45-67-AB-89", "02-23-45-76-BA-98"])
        XCTAssertEqual(reading.left, BatteryLevel(percent: 78, isCharging: true))
        XCTAssertEqual(reading.right, BatteryLevel(percent: 79, isCharging: false))
        XCTAssertEqual(reading.chargingCase, BatteryLevel(percent: 99, isCharging: false))
    }

    func testUnknownAndOutOfRangeReadings() throws {
        var bytes = leftCharging
        bytes[7] = 0xFF
        bytes[8] = 101
        let reading = try XCTUnwrap(RedmiBuds4ProAdvertisement(Data(bytes)))
        XCTAssertEqual(reading.left, .unknown)
        XCTAssertEqual(reading.right, .unknown)
        XCTAssertEqual(reading.chargingCase.percent, 99)
    }

    func testReadsBaseAdvertisementWithoutExtendedFields() throws {
        let base = try XCTUnwrap(RedmiBuds4ProAdvertisement(Data(leftCharging.prefix(26))))
        let extended = try XCTUnwrap(RedmiBuds4ProAdvertisement(Data(leftCharging)))
        XCTAssertEqual(base.addresses, extended.addresses)
        XCTAssertEqual(base.left, extended.left)
        XCTAssertEqual(base.right, extended.right)
        XCTAssertEqual(base.chargingCase, extended.chargingCase)
    }

    func testRejectsTruncatedAndUnrelatedFrames() {
        XCTAssertNil(RedmiBuds4ProAdvertisement(Data(leftCharging.prefix(25))))
        XCTAssertNil(RedmiBuds4ProAdvertisement(Data(leftCharging.dropLast())))
        var bytes = leftCharging
        bytes[4] = 0x36
        XCTAssertNil(RedmiBuds4ProAdvertisement(Data(bytes)))
        bytes = leftCharging
        bytes[20] ^= 1
        XCTAssertNil(RedmiBuds4ProAdvertisement(Data(bytes)))
    }
}
