import XCTest
@testable import MiPodsCore

final class RedmiBuds4ProModeTests: XCTestCase {
    func testReadsTheThreeConfirmedModes() {
        for mode: NoiseMode in [.off, .anc, .transparency] {
            let config = RedmiBuds4ProModeConfig(payload: [4, 0, 11, mode.rawByte, 0])
            XCTAssertEqual(config?.mode, mode)
            XCTAssertEqual(config?.strength, 0)
        }
    }

    func testRejectsUnrelatedOrUnsupportedConfigurations() {
        XCTAssertNil(RedmiBuds4ProModeConfig(payload: [4, 0, 12, 1, 0]))
        XCTAssertNil(RedmiBuds4ProModeConfig(payload: [4, 0, 11, 3, 0]))
        XCTAssertNil(RedmiBuds4ProModeConfig(payload: [4, 0, 11, 1]))
    }

    func testModeCommandPreservesStrength() {
        XCTAssertEqual(
            RedmiBuds4ProModeConfig.payload(for: .anc, strength: 2),
            [4, 0, 11, 1, 2]
        )
    }

    func testFrameDecoderPreservesRejectedCommandStatus() throws {
        let frame = Message(type: .response, opcode: Opcode.setConfig.rawValue, sequence: 4, status: 4)
        var decoder = FrameDecoder()
        let decoded = try XCTUnwrap(decoder.feed(frame.encode()).first)
        XCTAssertEqual(decoded.sequence, 4)
        XCTAssertEqual(decoded.status, 4)
    }

    func testBatteryQueryDecodesAllThreeReadings() throws {
        let battery = try XCTUnwrap(RedmiBuds4ProBattery(
            payload: [0x04, 0x07, 0x43, 0x3E, 0x63], attribute: 0x07
        ))
        XCTAssertEqual(battery.left.percent, 67)
        XCTAssertEqual(battery.right.percent, 62)
        XCTAssertEqual(battery.chargingCase.percent, 99)
    }

    func testBatteryReportRejectsOtherAttributesAndShortValues() throws {
        XCTAssertNil(RedmiBuds4ProBattery(payload: [0x04, 0x07, 0x43, 0x3E, 0x63], attribute: 0x00))
        XCTAssertNil(RedmiBuds4ProBattery(payload: [0x03, 0x00, 0x43, 0x3E], attribute: 0x00))
        let battery = try XCTUnwrap(RedmiBuds4ProBattery(
            payload: [0x04, 0x00, 0xC3, 0xFF, 0x63], attribute: 0x00
        ))
        XCTAssertEqual(battery.left, BatteryLevel(percent: 67, isCharging: true))
        XCTAssertEqual(battery.right, .unknown)
    }
}
