import CoreBluetooth
import Foundation

/// Edifier's BLE control channel.
///
/// SimpleEdifier (Android) drives Edifier's noise control over a BLE GATT service
/// rather than classic Bluetooth. This transport does the same on macOS:
///
/// - Service `00001000-0000-1000-8991-00805F9B34FB`, or the alternate service
///   whose UUID carries `…-1a48-11e9-ab14-d663bd873d93`.
/// - Notify characteristic `…8992…` / `48090001-…`, write characteristic
///   `…8993…` / `48090002-…`.
///
/// The headset advertises as `EDIFIER BLE`, not under its paired name, so the
/// scan matches on that name (and on the control service UUID). The app only
/// drives one Edifier at a time: the listening-mode model enables the control
/// only when exactly one Edifier is connected.
final class EdifierBLETransport: NSObject, @unchecked Sendable {

    static let primaryService = CBUUID(string: "00001000-0000-1000-8991-00805F9B34FB")
    static let primaryNotify = CBUUID(string: "00001000-0000-1000-8992-00805F9B34FB")
    static let primaryWrite = CBUUID(string: "00001000-0000-1000-8993-00805F9B34FB")

    static let alternateService = CBUUID(string: "48090000-1A48-11E9-AB14-D663BD873D93")
    static let alternateNotify = CBUUID(string: "48090001-1A48-11E9-AB14-D663BD873D93")
    static let alternateWrite = CBUUID(string: "48090002-1A48-11E9-AB14-D663BD873D93")

    private static let alternateServiceSuffix = "1a48-11e9-ab14-d663bd873d93"
    private static let connectTimeout: TimeInterval = 12

    private final class QueuedRequest {
        let payload: [UInt8]
        let commands: [UInt8]
        let timeout: TimeInterval
        let continuation: CheckedContinuation<[UInt8], Error>
        var timeoutWork: DispatchWorkItem?

        init(
            payload: [UInt8],
            commands: [UInt8],
            timeout: TimeInterval,
            continuation: CheckedContinuation<[UInt8], Error>
        ) {
            self.payload = payload
            self.commands = commands
            self.timeout = timeout
            self.continuation = continuation
        }
    }

    private let queue = DispatchQueue(label: "BudsBridge.EdifierBLE", qos: .userInitiated)

    // All fields below are touched only on `queue`.
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var notifyCharacteristic: CBCharacteristic?
    private var writeCharacteristic: CBCharacteristic?
    private var isReady = false
    private var isScanning = false
    private var connectWaiters: [CheckedContinuation<Void, Error>] = []
    private var connectTimeoutWork: DispatchWorkItem?
    /// Response-waiting reads are serialized. A panel refresh and a user action
    /// can overlap; queueing lets the action's read-back wait for the refresh
    /// instead of failing with a spurious "busy".
    private var requestQueue: [QueuedRequest] = []
    private var inFlight: QueuedRequest?

    // MARK: - Public API

    private static let verbose = ProcessInfo.processInfo.environment["BUDSBRIDGE_VERBOSE"] == "1"

    /// Reads the current noise mode, EQ preset and, when the device answers, its
    /// battery.
    func snapshot() async throws -> EdifierSnapshot {
        let state = try await readNoiseState()
        var battery: Int?
        if let batteryReply = try? await request(EdifierCommand.readBattery, expecting: 0xD0),
           let level = batteryReply.first, level <= 100 {
            battery = Int(level)
        }
        let eq = try? await readEqMode()
        return EdifierSnapshot(state: state, battery: battery, eq: eq)
    }

    func state() async throws -> EdifierNoiseState {
        try await readNoiseState()
    }

    private func readNoiseState() async throws -> EdifierNoiseState {
        let reply = try await request(EdifierCommand.readState, expecting: 0xCC)
        guard let rawMode = reply.first,
              let mode = EdifierNoiseMode(rawValue: rawMode) else {
            throw EdifierError.malformedResponse
        }
        return EdifierNoiseState(mode: mode)
    }

    /// The EQ preset the headset currently reports.
    func readEqMode() async throws -> EdifierEqMode {
        // W820NB echoes 0xD5; some references document 0x95.
        let reply = try await request(EdifierCommand.readEq, expecting: [0xD5, 0x95])
        guard let rawMode = reply.first,
              let mode = EdifierEqMode(rawValue: rawMode) else {
            throw EdifierError.malformedResponse
        }
        return mode
    }

    /// Sets an EQ preset and returns the preset read back from the device.
    func setEqMode(_ mode: EdifierEqMode) async throws -> EdifierEqMode {
        let started = Date()
        log("情景模式：写入 \(mode.displayName)（\(mode.rawValue)）")
        try await write(EdifierCommand.setEq(mode))
        for attempt in 0..<10 {
            try await Task.sleep(for: .milliseconds(attempt == 0 ? 300 : 150))
            do {
                let current = try await readEqMode()
                log("情景模式：第 \(attempt + 1) 次回读 \(current.displayName)"
                    + " @\(Int(Date().timeIntervalSince(started) * 1000))ms")
                if current == mode { return current }
            } catch {
                log("情景模式：第 \(attempt + 1) 次回读失败 \(error)")
            }
        }
        let final = try await readEqMode()
        log("情景模式：回读预算用尽，最终 \(final.displayName)")
        return final
    }

    /// Sets the noise mode and returns the state read back from the device.
    /// A write success alone is never treated as confirmation.
    func setMode(_ mode: EdifierNoiseMode) async throws -> EdifierNoiseState {
        let started = Date()
        log("设置：写入 \(mode)（\(mode.rawValue)）")
        try await write(EdifierCommand.setNoise(mode))
        for attempt in 0..<14 {
            try await Task.sleep(for: .milliseconds(attempt == 0 ? 400 : 200))
            do {
                let current = try await readNoiseState()
                log("设置：第 \(attempt + 1) 次回读 \(current.mode)"
                    + " @\(Int(Date().timeIntervalSince(started) * 1000))ms")
                if current.mode == mode { return current }
            } catch {
                log("设置：第 \(attempt + 1) 次回读失败 \(error)")
            }
        }
        let final = try await readNoiseState()
        log("设置：回读预算用尽，最终 \(final.mode)")
        return final
    }

    private func log(_ message: String) {
        guard Self.verbose else { return }
        print("EDIFIER \(message)")
        fflush(stdout)
    }

    /// Drops the BLE link and fails any outstanding work.
    func close() {
        queue.async {
            self.stopScan()
            if let peripheral = self.peripheral {
                self.central?.cancelPeripheralConnection(peripheral)
            }
            self.resetLink()
            self.failAllRequests(.connectionFailed)
            self.failConnectWaiters(.connectionFailed)
            self.central?.delegate = nil
            self.central = nil
        }
    }

    // MARK: - Requests

    private func request(
        _ payload: [UInt8],
        expecting command: UInt8,
        timeout: TimeInterval = 2
    ) async throws -> [UInt8] {
        try await request(payload, expecting: [command], timeout: timeout)
    }

    private func request(
        _ payload: [UInt8],
        expecting commands: [UInt8],
        timeout: TimeInterval = 2
    ) async throws -> [UInt8] {
        try await ensureConnected()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[UInt8], Error>) in
            queue.async {
                guard self.isReady,
                      self.peripheral != nil,
                      self.writeCharacteristic != nil else {
                    continuation.resume(throwing: EdifierError.channelUnavailable)
                    return
                }
                self.requestQueue.append(
                    QueuedRequest(
                        payload: payload,
                        commands: commands,
                        timeout: timeout,
                        continuation: continuation
                    )
                )
                self.drainRequestQueue()
            }
        }
    }

    /// Writes the next queued read and starts its timeout. Called after every
    /// completion so one read always owns the response channel at a time.
    private func drainRequestQueue() {
        guard inFlight == nil, !requestQueue.isEmpty else { return }
        guard isReady,
              let peripheral,
              let characteristic = writeCharacteristic else {
            failAllRequests(.channelUnavailable)
            return
        }

        let request = requestQueue.removeFirst()
        inFlight = request
        let work = DispatchWorkItem { [weak self, weak request] in
            guard let self, let request, self.inFlight === request else { return }
            self.finishRequest(request, with: .failure(.timeout))
        }
        request.timeoutWork = work
        queue.asyncAfter(deadline: .now() + request.timeout, execute: work)
        write(request.payload, to: peripheral, characteristic: characteristic)
    }

    private func finishRequest(
        _ request: QueuedRequest,
        with result: Result<[UInt8], EdifierError>
    ) {
        guard inFlight === request else { return }
        request.timeoutWork?.cancel()
        request.timeoutWork = nil
        inFlight = nil
        request.continuation.resume(with: result)
        drainRequestQueue()
    }

    private func failAllRequests(_ error: EdifierError) {
        if let inFlight {
            inFlight.timeoutWork?.cancel()
            inFlight.timeoutWork = nil
            self.inFlight = nil
            inFlight.continuation.resume(throwing: error)
        }
        let queued = requestQueue
        requestQueue.removeAll()
        for request in queued {
            request.timeoutWork?.cancel()
            request.continuation.resume(throwing: error)
        }
    }

    private func write(_ payload: [UInt8]) async throws {
        try await ensureConnected()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard self.isReady,
                      let peripheral = self.peripheral,
                      let characteristic = self.writeCharacteristic else {
                    continuation.resume(throwing: EdifierError.channelUnavailable)
                    return
                }
                self.write(payload, to: peripheral, characteristic: characteristic)
                continuation.resume()
            }
        }
    }

    private func write(
        _ payload: [UInt8],
        to peripheral: CBPeripheral,
        characteristic: CBCharacteristic
    ) {
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.write)
            ? .withResponse
            : .withoutResponse
        peripheral.writeValue(Data(EdifierFrame.encode(payload)), for: characteristic, type: type)
    }

    // MARK: - Connection

    private func ensureConnected() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { self.enqueueConnect(continuation) }
        }
    }

    private func enqueueConnect(_ continuation: CheckedContinuation<Void, Error>) {
        if isReady {
            continuation.resume()
            return
        }
        if let central {
            switch central.state {
            case .poweredOff, .unauthorized, .unsupported:
                continuation.resume(throwing: EdifierError.bluetoothUnavailable)
                return
            default:
                break
            }
        }

        connectWaiters.append(continuation)
        if central == nil {
            central = CBCentralManager(
                delegate: self,
                queue: queue,
                options: [CBCentralManagerOptionShowPowerAlertKey: false]
            )
        }
        startScanIfPossible()
        scheduleConnectTimeout()
    }

    private func startScanIfPossible() {
        guard let central,
              central.state == .poweredOn,
              !isReady,
              peripheral == nil,
              !isScanning,
              !connectWaiters.isEmpty else { return }

        // A BLE control link the system already holds can be re-used without a scan.
        let connected = central.retrieveConnectedPeripherals(
            withServices: [Self.primaryService, Self.alternateService]
        )
        if let target = connected.first {
            connect(target)
            return
        }

        isScanning = true
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
    }

    private func connect(_ target: CBPeripheral) {
        stopScan()
        peripheral = target
        target.delegate = self
        central?.connect(target, options: nil)
    }

    private func stopScan() {
        if isScanning {
            central?.stopScan()
            isScanning = false
        }
    }

    private func scheduleConnectTimeout() {
        guard connectTimeoutWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.connectTimeoutWork = nil
            self.stopScan()
            self.failConnectWaiters(.timeout)
        }
        connectTimeoutWork = work
        queue.asyncAfter(deadline: .now() + Self.connectTimeout, execute: work)
    }

    private func markReady() {
        isReady = true
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
        let waiters = connectWaiters
        connectWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func failConnectWaiters(_ error: EdifierError) {
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
        let waiters = connectWaiters
        connectWaiters.removeAll()
        for waiter in waiters { waiter.resume(throwing: error) }
    }

    private func resetLink() {
        isReady = false
        isScanning = false
        peripheral = nil
        notifyCharacteristic = nil
        writeCharacteristic = nil
    }

    private func matchesControlService(_ uuid: CBUUID) -> Bool {
        uuid == Self.primaryService
            || uuid == Self.alternateService
            || uuid.uuidString.lowercased().contains(Self.alternateServiceSuffix)
    }
}

// MARK: - CBCentralManagerDelegate

extension EdifierBLETransport: CBCentralManagerDelegate {

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            startScanIfPossible()
        case .poweredOff, .unauthorized, .unsupported:
            failAllRequests(.bluetoothUnavailable)
            failConnectWaiters(.bluetoothUnavailable)
        default:
            break
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard !isReady, self.peripheral == nil else { return }

        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = peripheral.name ?? advertisedName ?? ""
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let isEdifier = name.lowercased().contains("edifier")
            || name.contains("漫步者")
            || services.contains(where: { matchesControlService($0) })
        guard isEdifier else { return }

        connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        resetLink()
        failConnectWaiters(.connectionFailed)
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        resetLink()
        failAllRequests(.connectionFailed)
        failConnectWaiters(.connectionFailed)
    }
}

// MARK: - CBPeripheralDelegate

extension EdifierBLETransport: CBPeripheralDelegate {

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil,
              let service = peripheral.services?.first(where: { matchesControlService($0.uuid) }) else {
            failConnectWaiters(.serviceNotFound)
            central?.cancelPeripheralConnection(peripheral)
            resetLink()
            return
        }
        peripheral.discoverCharacteristics(nil, for: service)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard error == nil else {
            failConnectWaiters(.channelUnavailable)
            return
        }
        let characteristics = service.characteristics ?? []
        let notify = characteristics.first {
            $0.uuid == Self.primaryNotify || $0.uuid == Self.alternateNotify
        } ?? characteristics.first { $0.properties.contains(.notify) }
        let write = characteristics.first {
            $0.uuid == Self.primaryWrite || $0.uuid == Self.alternateWrite
        } ?? characteristics.first {
            $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse)
        }

        guard let notify, let write else {
            failConnectWaiters(.channelUnavailable)
            central?.cancelPeripheralConnection(peripheral)
            resetLink()
            return
        }
        notifyCharacteristic = notify
        writeCharacteristic = write
        log("通道：write=\(write.uuid) props=0x\(String(write.properties.rawValue, radix: 16))"
            + " notify=\(notify.uuid) props=0x\(String(notify.properties.rawValue, radix: 16))")
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard characteristic == notifyCharacteristic else { return }
        if error != nil {
            failAllRequests(.connectionFailed)
            failConnectWaiters(.connectionFailed)
            return
        }
        if characteristic.isNotifying, writeCharacteristic != nil {
            markReady()
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard characteristic == notifyCharacteristic,
              error == nil,
              let data = characteristic.value,
              let frame = EdifierFrame.decode([UInt8](data)) else { return }

        log("收到：cmd=0x\(String(frame.command, radix: 16)) "
            + "payload=\(frame.payload.map { String(format: "%02X", $0) }.joined(separator: " "))")

        guard let request = inFlight,
              request.commands.contains(frame.command) else { return }

        finishRequest(request, with: .success(frame.payload))
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        if error != nil {
            failAllRequests(.connectionFailed)
        }
    }
}
