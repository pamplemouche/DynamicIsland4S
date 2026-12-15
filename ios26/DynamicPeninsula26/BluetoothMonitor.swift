import Combine
import CoreBluetooth
import Foundation

/// Bluetooth accessory watcher, public API only.
///
/// What a jailed app can actually see:
/// - Peripherals already connected to the system that expose one of the
///   services we ask about (`retrieveConnectedPeripherals`). In practice
///   that means BLE accessories; classic Bluetooth audio (most AirPods
///   connections) is largely invisible to CoreBluetooth.
/// - The standard BLE Battery Service (0x180F / characteristic 0x2A19)
///   when a peripheral exposes it. Many headsets do not: AirPods report
///   their battery through a private channel, so `batteryPercent` will
///   usually stay `nil` for them and only the name shows up.
///
/// The central manager is created lazily in `start()` so the Bluetooth
/// permission prompt appears when the feature is enabled, not at launch.
/// A refused authorization is exposed as state, never a crash.
final class BluetoothMonitor: NSObject, ObservableObject {
    /// Name of the first connected peripheral we could identify.
    @Published private(set) var connectedDeviceName: String?
    /// All connected peripheral names we could identify.
    @Published private(set) var connectedDeviceNames: [String] = []
    /// Battery level 0-100 when the peripheral exposes 0x2A19, else nil.
    @Published private(set) var batteryPercent: Int?
    /// True when at least one known peripheral is connected.
    @Published private(set) var isConnected = false
    /// Raw manager state, for UI copy ("Bluetooth éteint", "refusé"…).
    @Published private(set) var managerState: CBManagerState = .unknown

    var isAuthorized: Bool {
        managerState != .unauthorized
    }

    var stateDescription: String {
        switch managerState {
        case .poweredOn: return "Bluetooth actif"
        case .poweredOff: return "Bluetooth éteint"
        case .unauthorized: return "Autorisation Bluetooth refusée"
        case .unsupported: return "Bluetooth non pris en charge"
        case .resetting: return "Bluetooth en cours de réinitialisation"
        case .unknown: return "État Bluetooth inconnu"
        @unknown default: return "État Bluetooth inconnu"
        }
    }

    private static let batteryService = CBUUID(string: "180F")
    private static let batteryLevel = CBUUID(string: "2A19")
    /// Services worth asking the system about: battery, plus the classic
    /// audio profiles, so connected headsets have a chance to appear.
    private static let watchedServices: [CBUUID] = [
        CBUUID(string: "180F"), // Battery Service
        CBUUID(string: "110B"), // Audio Sink (A2DP)
        CBUUID(string: "1108"), // Headset (HSP)
        CBUUID(string: "111E"), // Hands-Free (HFP)
        CBUUID(string: "110A"), // Audio Source
    ]

    private var central: CBCentralManager?
    /// Strong references: CoreBluetooth does not retain peripherals.
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var batteryPeripheralID: UUID?

    /// Create the central manager (triggers the permission prompt the
    /// first time) and start watching. Safe to call repeatedly.
    func start() {
        guard central == nil else {
            refreshConnectedPeripherals()
            return
        }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func stop() {
        if let central {
            for peripheral in peripherals.values
            where peripheral.state == .connected || peripheral.state == .connecting {
                central.cancelPeripheralConnection(peripheral)
            }
        }
        peripherals.removeAll()
        batteryPeripheralID = nil
        connectedDeviceName = nil
        connectedDeviceNames = []
        batteryPercent = nil
        isConnected = false
    }

    /// Re-ask the system which watched peripherals are connected.
    /// Call on foregrounding or when the user opens the settings.
    func refreshConnectedPeripherals() {
        guard let central, central.state == .poweredOn else { return }
        let connected = central.retrieveConnectedPeripherals(
            withServices: Self.watchedServices)
        adopt(connected)
    }

    private func adopt(_ connected: [CBPeripheral]) {
        let knownIDs = Set(connected.map { $0.identifier })
        // Drop peripherals the system no longer reports as connected,
        // unless we hold an active connection to read their battery.
        peripherals = peripherals.filter { id, peripheral in
            knownIDs.contains(id) || peripheral.state == .connected
        }
        for peripheral in connected {
            peripherals[peripheral.identifier] = peripheral
            peripheral.delegate = self
            if peripheral.state == .disconnected {
                central?.connect(peripheral, options: nil)
            } else if peripheral.state == .connected {
                peripheral.discoverServices([Self.batteryService])
            }
        }
        publishNames()
    }

    private func publishNames() {
        let names = peripherals.values
            .filter { $0.state == .connected || $0.state == .connecting }
            .compactMap { $0.name }
            .sorted()
        connectedDeviceNames = names
        connectedDeviceName = names.first
        isConnected = !peripherals.isEmpty
        if !isConnected {
            batteryPercent = nil
            batteryPeripheralID = nil
        }
    }
}

extension BluetoothMonitor: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        managerState = central.state
        switch central.state {
        case .poweredOn:
            refreshConnectedPeripherals()
        case .unauthorized, .poweredOff, .unsupported:
            peripherals.removeAll()
            batteryPeripheralID = nil
            batteryPercent = nil
            publishNames()
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        peripheral.discoverServices([Self.batteryService])
        publishNames()
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        peripherals.removeValue(forKey: peripheral.identifier)
        if batteryPeripheralID == peripheral.identifier {
            batteryPeripheralID = nil
            batteryPercent = nil
        }
        publishNames()
        // The system may still consider it connected (e.g. audio kept
        // alive); re-check rather than assuming it is gone.
        refreshConnectedPeripherals()
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        // Keep the name if the system reported it as connected; only
        // the battery read is unavailable. Never crash on failure.
        publishNames()
    }
}

extension BluetoothMonitor: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverServices error: Error?) {
        guard error == nil,
              let service = peripheral.services?.first(where: {
                  $0.uuid == Self.batteryService
              }) else { return }
        peripheral.discoverCharacteristics([Self.batteryLevel], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard error == nil,
              let characteristic = service.characteristics?.first(where: {
                  $0.uuid == Self.batteryLevel
              }) else { return }
        peripheral.readValue(for: characteristic)
        if characteristic.properties.contains(.notify) {
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard error == nil,
              characteristic.uuid == Self.batteryLevel,
              let data = characteristic.value,
              let first = data.first else { return }
        // 0x2A19 is a single uint8 percentage.
        batteryPercent = min(100, Int(first))
        batteryPeripheralID = peripheral.identifier
        if connectedDeviceName == nil {
            connectedDeviceName = peripheral.name
        }
        isConnected = true
    }
}
