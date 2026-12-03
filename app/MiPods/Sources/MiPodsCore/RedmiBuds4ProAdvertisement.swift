import Foundation

struct RedmiBuds4ProBattery: Equatable {
    let left: BatteryLevel
    let right: BatteryLevel
    let chargingCase: BatteryLevel

    init(left: BatteryLevel, right: BatteryLevel, chargingCase: BatteryLevel) {
        self.left = left
        self.right = right
        self.chargingCase = chargingCase
    }

    init?(payload: [UInt8], attribute: UInt8) {
        guard let data = TLV.parse(payload).first(where: { $0.index == attribute })?.data,
              data.count == 3 else { return nil }
        self.init(left: Self.level(data[0]), right: Self.level(data[1]), chargingCase: Self.level(data[2]))
    }

    static func level(_ byte: UInt8) -> BatteryLevel {
        guard (byte & 0x7F) <= 100 else { return .unknown }
        return BatteryLevel(raw: byte)
    }
}

/// Manufacturer data from the M2132E1 quick-connect broadcast.
struct RedmiBuds4ProAdvertisement {
    let addresses: [String]
    let left: BatteryLevel
    let right: BatteryLevel
    let chargingCase: BatteryLevel

    init?(_ data: Data) {
        let bytes = Array(data)
        // macOS can deliver the base manufacturer data before the extended fields arrive.
        guard bytes.count == 26 || bytes.count == 38,
              bytes.starts(with: [0x8F, 0x03, 0x16, 0x01, 0x10]),
              bytes[13..<16].elementsEqual(bytes[20..<23]) else { return nil }

        // The two earbud addresses change order when the active earbud changes.
        addresses = [13, 20].map { offset in
            [1, 0, 2, 5, 4, 3]
                .map { String(format: "%02X", bytes[offset + $0]) }
                .joined(separator: "-")
        }
        left = RedmiBuds4ProBattery.level(bytes[7])
        right = RedmiBuds4ProBattery.level(bytes[8])
        chargingCase = RedmiBuds4ProBattery.level(bytes[9])
    }
}
