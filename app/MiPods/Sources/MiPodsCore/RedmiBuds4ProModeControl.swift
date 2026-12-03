import Foundation
import IOBluetooth

struct RedmiBuds4ProModeConfig {
    static let identifier: [UInt8] = [0x00, 0x0B]
    let mode: NoiseMode
    let strength: UInt8

    init?(payload: [UInt8]) {
        guard payload.count == 5, payload[0] == 4,
              payload[1...2].elementsEqual(Self.identifier),
              let mode = NoiseMode(rawByte: payload[3]), mode != .windNoise else { return nil }
        self.mode = mode
        strength = payload[4]
    }

    static func payload(for mode: NoiseMode, strength: UInt8) -> [UInt8] {
        [4] + identifier + [mode.rawByte, strength]
    }
}

/// Reads battery and controls listening modes on a paired M2132E1 via Xiaomi's FD2D service.
@MainActor
final class RedmiBuds4ProModeControl: NSObject {
    enum Update {
        case connecting
        case changing
        case confirmed(NoiseMode, applied: Bool)
        case battery(RedmiBuds4ProBattery)
        case unavailable
    }

    enum Session {
        case battery
        case panel
    }

    private static let serviceUUID = IOBluetoothSDPUUID(data: Data([
        0, 0, 0xFD, 0x2D, 0, 0, 0x10, 0, 0x80, 0, 0, 0x80, 0x5F, 0x9B, 0x34, 0xFB,
    ]))

    var onUpdate: ((Update) -> Void)?
    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var decoder = FrameDecoder()
    private var timeout: Task<Void, Never>?
    private var sequence: UInt8 = 0
    private var pending: (opcode: Opcode, sequence: UInt8)?
    private var challenge = [UInt8]()
    private var hostConfirmed = false
    private var answeredPeer = false
    private var peerConfirmed = false
    private var didQuery = false
    private var strengths: [NoiseMode: UInt8] = [:]
    private var requestedMode: NoiseMode?
    private var session: Session = .battery
    private var readModeAfterBattery = false

    var isActive: Bool { device != nil }

    func start(address: String, session: Session = .panel) {
        if isActive {
            if self.session == .battery, session == .panel {
                self.session = .panel
                readModeAfterBattery = true
                onUpdate?(.connecting)
            }
            return
        }
        guard let device = IOBluetoothDevice(addressString: address),
              device.isPaired(), device.isConnected(),
              device.name?.caseInsensitiveCompare("Redmi Buds 4 Pro") == .orderedSame else {
            onUpdate?(.unavailable)
            return
        }

        self.device = device
        self.session = session
        readModeAfterBattery = session == .panel
        if session == .panel { onUpdate?(.connecting) }
        startTimeout(seconds: 8)
        if device.getServiceRecord(for: Self.serviceUUID) != nil {
            openChannel(on: device)
        } else if device.performSDPQuery(self, uuids: [Self.serviceUUID]) != kIOReturnSuccess {
            fail()
        }
    }

    func stop() {
        timeout?.cancel()
        timeout = nil
        let channelToClose = channel
        channel = nil
        device = nil
        _ = channelToClose?.close()
        decoder = FrameDecoder()
        sequence = 0
        pending = nil
        challenge.removeAll()
        hostConfirmed = false
        answeredPeer = false
        peerConfirmed = false
        didQuery = false
        strengths.removeAll()
        requestedMode = nil
        session = .battery
        readModeAfterBattery = false
    }

    func refresh() {
        guard isActive, hostConfirmed, peerConfirmed, pending == nil else { return }
        readModeAfterBattery = session == .panel
        refreshBattery()
    }

    func refreshBattery() {
        guard isActive, hostConfirmed, peerConfirmed, pending == nil else { return }
        startTimeout(seconds: 4)
        request(.getDeviceInfo, [0, 0, 0, 0x80])
    }

    func setMode(_ mode: NoiseMode) {
        guard hostConfirmed, peerConfirmed, !strengths.isEmpty, pending == nil,
              mode != .windNoise, device?.isConnected() == true else { return }
        requestedMode = mode
        onUpdate?(.changing)
        startTimeout(seconds: 4)
        request(.setConfig, RedmiBuds4ProModeConfig.payload(for: mode, strength: strengths[mode] ?? 0))
    }

    private func openChannel(on device: IOBluetoothDevice) {
        guard let record = device.getServiceRecord(for: Self.serviceUUID) else { fail(); return }
        var channelID: BluetoothRFCOMMChannelID = 0
        guard record.getRFCOMMChannelID(&channelID) == kIOReturnSuccess,
              device.openRFCOMMChannelAsync(&channel, withChannelID: channelID, delegate: self)
                == kIOReturnSuccess else { fail(); return }
    }

    private func startTimeout(seconds: UInt64) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) }
            catch { return }
            self?.fail()
        }
    }

    private func fail() {
        let hadPanel = session == .panel
        stop()
        if hadPanel { onUpdate?(.unavailable) }
    }

    private func write(_ type: MessageType, _ opcode: Opcode, sequence: UInt8, payload: [UInt8]) {
        guard let channel, channel.isOpen() else { fail(); return }
        var bytes = Message(type: type, opcode: opcode.rawValue, sequence: sequence, payload: payload).encode()
        let length = UInt16(bytes.count)
        if bytes.withUnsafeMutableBytes({ channel.writeSync($0.baseAddress, length: length) }) != kIOReturnSuccess {
            fail()
        }
    }

    private func request(_ opcode: Opcode, _ payload: [UInt8]) {
        sequence &+= 1
        pending = (opcode, sequence)
        write(.phoneRequest, opcode, sequence: sequence, payload: payload)
    }

    private func readInitialBattery() {
        guard hostConfirmed, peerConfirmed, !didQuery else { return }
        didQuery = true
        refreshBattery()
    }

    private func finishBatteryRead(_ battery: RedmiBuds4ProBattery?) {
        if session == .battery {
            stop()
        } else if readModeAfterBattery {
            readModeAfterBattery = false
            startTimeout(seconds: 4)
            request(.getConfig, RedmiBuds4ProModeConfig.identifier)
        } else {
            timeout?.cancel()
            timeout = nil
        }
        if let battery { onUpdate?(.battery(battery)) }
    }

    private func receive(_ message: Message) {
        guard let opcode = Opcode(rawValue: message.opcode) else { return }
        if message.type.isRequest {
            receiveRequest(opcode, message)
            return
        }
        guard let pending, pending.opcode == opcode, pending.sequence == message.sequence else { return }
        self.pending = nil
        guard message.status == 0 else {
            if opcode == .setConfig {
                request(.getConfig, RedmiBuds4ProModeConfig.identifier)
            } else if opcode == .getDeviceInfo {
                finishBatteryRead(nil)
            } else {
                fail()
            }
            return
        }

        switch opcode {
        case .authChallenge:
            guard let answer = SAFER.response(to: challenge), message.payload == [1] + answer else {
                fail()
                return
            }
            request(.authConfirm, [1, 0])
        case .authConfirm:
            guard message.payload == [1] else { fail(); return }
            hostConfirmed = true
            readInitialBattery()
        case .getDeviceInfo:
            finishBatteryRead(RedmiBuds4ProBattery(payload: message.payload, attribute: 0x07))
        case .getConfig:
            guard let config = RedmiBuds4ProModeConfig(payload: message.payload) else { fail(); return }
            timeout?.cancel()
            timeout = nil
            strengths[config.mode] = config.strength
            let applied = requestedMode.map { $0 == config.mode } ?? true
            requestedMode = nil
            onUpdate?(.confirmed(config.mode, applied: applied))
        case .setConfig:
            request(.getConfig, RedmiBuds4ProModeConfig.identifier)
        default:
            break
        }
    }

    private func receiveRequest(_ opcode: Opcode, _ message: Message) {
        switch opcode {
        case .authChallenge:
            guard !peerConfirmed, message.payload.first == 1,
                  let answer = SAFER.response(to: Array(message.payload.dropFirst())) else { return }
            write(.response, opcode, sequence: message.sequence, payload: [1] + answer)
            answeredPeer = isActive
        case .authConfirm:
            guard answeredPeer, message.payload == [1, 0] else { return }
            write(.response, opcode, sequence: message.sequence, payload: [1])
            peerConfirmed = isActive
            readInitialBattery()
        case .notifyConfig, .reportStatus:
            guard hostConfirmed, peerConfirmed else { return }
            write(.response, opcode, sequence: message.sequence, payload: [])
            if isActive, opcode == .reportStatus,
               let battery = RedmiBuds4ProBattery(payload: message.payload, attribute: 0x00) {
                onUpdate?(.battery(battery))
            }
            guard isActive, pending == nil, opcode == .notifyConfig,
                  let config = RedmiBuds4ProModeConfig(payload: message.payload) else { return }
            strengths[config.mode] = config.strength
            onUpdate?(.confirmed(config.mode, applied: true))
        default:
            break
        }
    }

    @objc(sdpQueryComplete:status:)
    nonisolated func sdpQueryComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        let deviceID = ObjectIdentifier(device)
        DispatchQueue.main.async { [weak self] in
            guard let self, let device = self.device, ObjectIdentifier(device) == deviceID else { return }
            if status == kIOReturnSuccess {
                self.openChannel(on: device)
            } else {
                self.fail()
            }
        }
    }
}

extension RedmiBuds4ProModeControl: IOBluetoothRFCOMMChannelDelegate {
    nonisolated func rfcommChannelOpenComplete(_ channel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        guard let channel else { return }
        let channelID = ObjectIdentifier(channel)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.channel.map(ObjectIdentifier.init) == channelID else { return }
            guard error == kIOReturnSuccess else { self.fail(); return }
            self.challenge = SAFER.randomChallenge()
            self.request(.authChallenge, [1] + self.challenge)
        }
    }

    nonisolated func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data: UnsafeMutableRawPointer!, length: Int) {
        guard let channel, let data, length > 0 else { return }
        let channelID = ObjectIdentifier(channel)
        let bytes = [UInt8](Data(bytes: data, count: length))
        DispatchQueue.main.async { [weak self] in
            guard let self, self.channel.map(ObjectIdentifier.init) == channelID else { return }
            for message in self.decoder.feed(bytes) {
                guard self.channel.map(ObjectIdentifier.init) == channelID else { break }
                self.receive(message)
            }
        }
    }

    nonisolated func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) {
        guard let channel else { return }
        let channelID = ObjectIdentifier(channel)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.channel.map(ObjectIdentifier.init) == channelID else { return }
            self.fail()
        }
    }
}
