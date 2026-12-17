import CoreBluetooth

/// One broadcast scan serves every offline remote; connections retain their own managers.
@MainActor
final class SharedBluetoothScanner: NSObject, @preconcurrency CBCentralManagerDelegate {
    static let shared = SharedBluetoothScanner()
    struct Advertisement {
        let identifier: UUID
        let name: String?
        let data: [String: Any]
    }
    private var central: CBCentralManager?
    private var recovery: Task<Void, Never>?
    private var attempts = 0

    static func retryDelay(authorization: CBManagerAuthorization, attempt: Int) -> TimeInterval? {
        guard BluetoothCentralRecoveryPolicy.unauthorizedEvent(for: authorization) == .transientUnauthorized,
              (0..<4).contains(attempt) else { return nil }
        return 0.5 * Double(1 << attempt)
    }

    private func cancelRecovery() {
        recovery?.cancel()
        recovery = nil
        attempts = 0
    }
    private lazy var subscriptions = BluetoothScanSubscriptions<Advertisement>(
        start: { [weak self] in self?.startScanning() },
        stop: { [weak self] in self?.central?.stopScan() }
    )

    func subscribe(_ observer: @escaping (Advertisement) -> Void) -> UUID {
        subscriptions.subscribe(observer)
    }

    func unsubscribe(_ token: UUID) {
        subscriptions.unsubscribe(token)
        if !subscriptions.hasObservers { cancelRecovery() }
    }

    private func startScanning() {
        guard recovery == nil else { return }
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main,
                options: [CBCentralManagerOptionShowPowerAlertKey: true])
        }
        guard let central, central.state == .poweredOn else { return }
        // Some compatible remotes advertise only a name; service filtering would lose them.
        central.scanForPeripherals(withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        if central.state == .poweredOn {
            cancelRecovery()
            if subscriptions.hasObservers { startScanning() }
            return
        }
        guard central.state == .unauthorized, subscriptions.hasObservers,
              let delay = Self.retryDelay(authorization: CBManager.authorization, attempt: attempts) else { return }
        central.delegate = nil
        self.central = nil
        attempts += 1
        AppLogger.shared.write("BLE SHARED_SCAN transient_unauthorized attempt=\(attempts) delay_s=\(delay)")
        recovery = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self else { return }
            self.recovery = nil
            guard self.subscriptions.hasObservers, CBManager.authorization == .allowedAlways else { return }
            self.startScanning()
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central else { return }
        subscriptions.publish(Advertisement(identifier: peripheral.identifier,
            name: VoiceRemoteAdmission.resolvedName(
                advertisedName: advertisementData[CBAdvertisementDataLocalNameKey] as? String,
                peripheralName: peripheral.name
            ),
            data: advertisementData))
    }
}

@MainActor
final class BluetoothScanSubscriptions<Advertisement> {
    private var observers: [UUID: (Advertisement) -> Void] = [:]
    private let start: () -> Void
    private let stop: () -> Void
    var hasObservers: Bool { !observers.isEmpty }

    init(start: @escaping () -> Void, stop: @escaping () -> Void) {
        self.start = start
        self.stop = stop
    }

    func subscribe(_ observer: @escaping (Advertisement) -> Void) -> UUID {
        let token = UUID()
        let wasEmpty = observers.isEmpty
        observers[token] = observer
        // A new reconnect attempt needs fresh discoveries even while another
        // remote keeps the shared scan alive. Restart clears CoreBluetooth deduplication.
        if !wasEmpty { stop() }
        start()
        return token
    }

    func unsubscribe(_ token: UUID) {
        guard observers.removeValue(forKey: token) != nil else { return }
        if observers.isEmpty { stop() }
    }

    func publish(_ advertisement: Advertisement) {
        for observer in Array(observers.values) { observer(advertisement) }
    }
}
