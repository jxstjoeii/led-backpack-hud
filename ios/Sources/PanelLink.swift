import CoreBluetooth
import Foundation

enum PanelError: LocalizedError {
    case disconnected
    case noReply

    var errorDescription: String? {
        switch self {
        case .disconnected: return "The backpack disconnected."
        case .noReply: return "The backpack did not answer."
        }
    }
}

/// Bluetooth connection to the backpack: finding it, connecting, writing
/// packets, and connecting again when it drops out of range.
@MainActor
final class PanelLink: NSObject, ObservableObject {
    enum State: Equatable {
        case idle
        case scanning
        case connecting
        case ready
        case reconnecting
    }

    struct Found: Identifiable, Equatable {
        let id: UUID
        let name: String
    }

    private static let service = CBUUID(string: "FFF0")
    private static let writeID = CBUUID(string: "FFF2")
    private static let notifyID = CBUUID(string: "FFF1")

    @Published private(set) var state: State = .idle
    @Published private(set) var found: [Found] = []
    @Published private(set) var name = "Backpack"
    @Published private(set) var problem: String?

    /// Called each time the backpack is connected and can take packets.
    var onReady: (() -> Void)?

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var builder = PacketBuilder()
    private var waiting: [UInt16: CheckedContinuation<PanelReply, Error>] = [:]
    private var wantsScan = false
    private var giveUp: Task<Void, Never>?

    // MARK: Connecting

    func scan() {
        problem = nil
        found = []
        wantsScan = true
        state = .scanning
        if let central {
            startScanIfPossible(central)
        } else {
            // Creating the manager is what shows the Bluetooth permission prompt.
            central = CBCentralManager(delegate: self, queue: .main)
        }
    }

    func stopScan() {
        wantsScan = false
        central?.stopScan()
        if state == .scanning { state = .idle }
    }

    func connect(_ item: Found) {
        guard let central, let target = peripherals[item.id] else { return }
        // Leave .scanning first, so stopScan does not pass through .idle.
        state = .connecting
        stopScan()
        peripheral = target
        target.delegate = self
        name = item.name
        central.connect(target)
        startGiveUpTimer(after: 20)
    }

    func disconnect() {
        giveUp?.cancel()
        wantsScan = false
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        dropConnection()
        peripheral = nil
        state = .idle
    }

    private func startScanIfPossible(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            // The backpack does not advertise its service, so match on the name.
            central.scanForPeripherals(withServices: nil)
        case .poweredOff:
            fail("Turn on Bluetooth, then connect again.")
        case .unauthorized:
            fail("Allow Bluetooth for this app in iPhone Settings.")
        case .unsupported:
            fail("This device has no Bluetooth.")
        default:
            break // Still starting. centralManagerDidUpdateState calls again.
        }
    }

    private func fail(_ message: String) {
        disconnect()
        problem = message
    }

    private func startGiveUpTimer(after seconds: UInt64) {
        giveUp?.cancel()
        giveUp = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.fail("Could not reach the backpack. Check that it is on and that no other app is using it.")
        }
    }

    private func dropConnection() {
        writeCharacteristic = nil
        let open = waiting
        waiting = [:]
        for continuation in open.values { continuation.resume(throwing: PanelError.disconnected) }
    }

    // MARK: Writing

    /// Sends a packet and does not wait for an answer.
    func send(_ payload: [UInt8]) async throws {
        try await waitForRoom()
        try write(builder.wrap(payload))
        // The panel drops packets that arrive closer together than this.
        try await Task.sleep(nanoseconds: 15_000_000)
    }

    /// Sends a packet and waits up to two seconds for the panel's answer.
    @discardableResult
    func ask(_ payload: [UInt8], _ kind: PacketBuilder.Kind = .command) async throws -> PanelReply {
        try await waitForRoom()
        let packet = builder.wrap(payload, kind)
        return try await withCheckedThrowingContinuation { continuation in
            waiting[packet.sno] = continuation
            do {
                try write(packet)
            } catch {
                waiting.removeValue(forKey: packet.sno)?.resume(throwing: error)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.waiting.removeValue(forKey: packet.sno)?.resume(throwing: PanelError.noReply)
            }
        }
    }

    private func write(_ packet: Packet) throws {
        guard let peripheral, let writeCharacteristic, peripheral.state == .connected else {
            throw PanelError.disconnected
        }
        peripheral.writeValue(packet.data, for: writeCharacteristic, type: .withoutResponse)
    }

    /// iOS throws packets away when its outgoing queue is full.
    private func waitForRoom() async throws {
        for _ in 0..<400 {
            guard let peripheral, writeCharacteristic != nil else { throw PanelError.disconnected }
            if peripheral.canSendWriteWithoutResponse { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        throw PanelError.noReply
    }
}

// The manager runs on the main queue, so every callback is already on the main actor.
extension PanelLink: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            if wantsScan {
                startScanIfPossible(central)
            } else if central.state == .poweredOff, state != .idle {
                fail("Bluetooth was turned off.")
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        MainActor.assumeIsolated {
            guard let name = advertised ?? peripheral.name, name.hasPrefix("YS"),
                  peripherals[peripheral.identifier] == nil
                    || !found.contains(where: { $0.id == peripheral.identifier }) else { return }
            peripherals[peripheral.identifier] = peripheral
            found.append(Found(id: peripheral.identifier, name: name))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            peripheral.discoverServices([Self.service])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        let message = error?.localizedDescription ?? "Could not connect to the backpack."
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            fail(message)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            dropConnection()
            // A pending connect waits until the backpack is back in range,
            // and it keeps waiting while the phone is locked.
            state = .reconnecting
            central.connect(peripheral)
            startGiveUpTimer(after: 600)
        }
    }
}

extension PanelLink: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
                fail("That device is not a YSKJ panel.")
                return
            }
            peripheral.discoverCharacteristics([Self.writeID, Self.notifyID], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        MainActor.assumeIsolated {
            guard let write = service.characteristics?.first(where: { $0.uuid == Self.writeID }),
                  let notify = service.characteristics?.first(where: { $0.uuid == Self.notifyID }) else {
                fail("That device is not a YSKJ panel.")
                return
            }
            writeCharacteristic = write
            peripheral.setNotifyValue(true, for: notify)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let message = error?.localizedDescription
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral, writeCharacteristic != nil else { return }
            if let message {
                fail(message)
                return
            }
            giveUp?.cancel()
            builder.reset()
            state = .ready
            onReady?()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        guard let data = characteristic.value, let reply = PanelReply(data) else { return }
        MainActor.assumeIsolated {
            waiting.removeValue(forKey: reply.sno)?.resume(returning: reply)
        }
    }
}
