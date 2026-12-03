import Foundation

/// Manufacturer data from the M2132E1 quick-connect broadcast.
struct RedmiBuds4ProAdvertisement {
    let addresses: [String]
    let left: BatteryLevel
    let right: BatteryLevel
    let chargingCase: BatteryLevel

    init?(_ data: Data) {
        let bytes = Array(data)
        guard bytes.count == 38,
              bytes.starts(with: [0x8F, 0x03, 0x16, 0x01, 0x10]),
              bytes[13..<16].elementsEqual(bytes[20..<23]) else { return nil }

        // The two earbud addresses change order when the active earbud changes.
        addresses = [13, 20].map { offset in
            [1, 0, 2, 5, 4, 3]
                .map { String(format: "%02X", bytes[offset + $0]) }
                .joined(separator: "-")
        }
        left = Self.battery(bytes[7])
        right = Self.battery(bytes[8])
        chargingCase = Self.battery(bytes[9])
    }

    private static func battery(_ byte: UInt8) -> BatteryLevel {
        guard (byte & 0x7F) <= 100 else { return .unknown }
        return BatteryLevel(raw: byte)
    }
}
