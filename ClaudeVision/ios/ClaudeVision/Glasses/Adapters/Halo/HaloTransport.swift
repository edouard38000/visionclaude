import CoreBluetooth
import Foundation

/// The Bluetooth link to Halo, behind a protocol so the adapter is tested
/// with a fake (`HaloGlasses` never touches CoreBluetooth itself).
@MainActor
protocol HaloTransport: AnyObject {
    /// Finds and connects to a Halo, subscribes to LUA RX, and returns the
    /// largest write (and notification) payload in bytes.
    func connect() async throws -> Int
    func disconnect()
    /// Writes on LUA TX (Lua, data packets, control signals).
    func writeLua(_ data: Data) async throws
    /// Writes on AUDIO TX (speaker PCM).
    func writeAudio(_ data: Data) async throws
    /// Every LUA RX notification, in order.
    var onPacket: ((Data) -> Void)? { get set }
    /// The link dropped (not called after `disconnect()`).
    var onDisconnect: (() -> Void)? { get set }
}

enum HaloLinkError: LocalizedError, Equatable {
    case bluetoothOff
    case notFound
    case missingCharacteristics
    case disconnected
    case timeout

    var errorDescription: String? {
        switch self {
        case .bluetoothOff: return "Bluetooth is off or not allowed"
        case .notFound: return "No Halo found nearby"
        case .missingCharacteristics: return "This device isn't a Halo"
        case .disconnected: return "Halo disconnected"
        case .timeout: return "Halo didn't answer"
        }
    }
}

/// CoreBluetooth implementation: scans for the Halo Lua Service, connects
/// to the first Halo it sees (iOS shows the pairing prompt on first use),
/// and writes without response where Halo allows it, paced by
/// `canSendWriteWithoutResponse`.
@MainActor
final class CoreBluetoothHaloTransport: NSObject, HaloTransport {
    var onPacket: ((Data) -> Void)?
    var onDisconnect: (() -> Void)?

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var luaTX: CBCharacteristic?
    private var audioTX: CBCharacteristic?
    private var connectContinuation: CheckedContinuation<Int, Error>?
    private var writeWaiters: [CheckedContinuation<Void, Error>] = []
    private var closing = false
    private let scanTimeout: TimeInterval

    private static let service = CBUUID(string: HaloUUID.service)
    private static let luaTXID = CBUUID(string: HaloUUID.luaTX)
    private static let luaRXID = CBUUID(string: HaloUUID.luaRX)
    private static let audioTXID = CBUUID(string: HaloUUID.audioTX)

    init(scanTimeout: TimeInterval = 15) {
        self.scanTimeout = scanTimeout
    }

    func connect() async throws -> Int {
        closing = false
        return try await withCheckedThrowingContinuation { continuation in
            connectContinuation = continuation
            if central == nil {
                central = CBCentralManager(delegate: self, queue: .main)
            } else {
                startScan()
            }
            let timeout = scanTimeout
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self, self.connectContinuation != nil else { return }
                self.failConnect(HaloLinkError.notFound)
            }
        }
    }

    func disconnect() {
        closing = true
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        reset()
        failConnect(HaloLinkError.disconnected)
    }

    func writeLua(_ data: Data) async throws {
        guard let peripheral, let luaTX else { throw HaloLinkError.disconnected }
        try await write(data, to: luaTX, on: peripheral)
    }

    func writeAudio(_ data: Data) async throws {
        guard let peripheral, let audioTX else { throw HaloLinkError.disconnected }
        try await write(data, to: audioTX, on: peripheral)
    }

    private func write(_ data: Data, to characteristic: CBCharacteristic, on peripheral: CBPeripheral) async throws {
        while !peripheral.canSendWriteWithoutResponse {
            try await withCheckedThrowingContinuation { writeWaiters.append($0) }
            guard self.peripheral === peripheral else { throw HaloLinkError.disconnected }
        }
        peripheral.writeValue(data, for: characteristic, type: .withoutResponse)
    }

    // MARK: Helpers

    private func startScan() {
        guard let central, central.state == .poweredOn else { return }
        if let known = central.retrieveConnectedPeripherals(withServices: [Self.service]).first {
            attach(known)
            return
        }
        central.scanForPeripherals(withServices: [Self.service])
    }

    private func attach(_ found: CBPeripheral) {
        central?.stopScan()
        peripheral = found
        found.delegate = self
        central?.connect(found)
    }

    private func reset() {
        peripheral = nil
        luaTX = nil
        audioTX = nil
        let waiters = writeWaiters
        writeWaiters = []
        waiters.forEach { $0.resume(throwing: HaloLinkError.disconnected) }
    }

    private func failConnect(_ error: Error) {
        guard let c = connectContinuation else { return }
        connectContinuation = nil
        c.resume(throwing: error)
    }

    private func finishConnect(_ peripheral: CBPeripheral) {
        guard let c = connectContinuation else { return }
        connectContinuation = nil
        c.resume(returning: peripheral.maximumWriteValueLength(for: .withoutResponse))
    }
}

extension CoreBluetoothHaloTransport: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn: if connectContinuation != nil { startScan() }
            case .unauthorized, .unsupported, .poweredOff: failConnect(HaloLinkError.bluetoothOff)
            default: break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            guard self.peripheral == nil else { return }
            attach(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            peripheral.discoverServices([Self.service])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            reset()
            failConnect(error ?? HaloLinkError.disconnected)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        MainActor.assumeIsolated {
            let wasConnecting = connectContinuation != nil
            reset()
            failConnect(error ?? HaloLinkError.disconnected)
            if !closing && !wasConnecting { onDisconnect?() }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
                failConnect(HaloLinkError.missingCharacteristics)
                return
            }
            peripheral.discoverCharacteristics([Self.luaTXID, Self.luaRXID, Self.audioTXID], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        MainActor.assumeIsolated {
            let chars = service.characteristics ?? []
            luaTX = chars.first { $0.uuid == Self.luaTXID }
            audioTX = chars.first { $0.uuid == Self.audioTXID }
            guard luaTX != nil, audioTX != nil, let rx = chars.first(where: { $0.uuid == Self.luaRXID }) else {
                failConnect(HaloLinkError.missingCharacteristics)
                return
            }
            // Subscribing needs the bonded link: iOS asks to pair here.
            peripheral.setNotifyValue(true, for: rx)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                                error: Error?) {
        MainActor.assumeIsolated {
            if let error { failConnect(error) } else if characteristic.isNotifying { finishConnect(peripheral) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        let value = characteristic.value
        MainActor.assumeIsolated {
            guard error == nil, let value else { return }
            onPacket?(value)
        }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            let waiters = writeWaiters
            writeWaiters = []
            waiters.forEach { $0.resume() }
        }
    }
}
