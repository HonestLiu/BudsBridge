import Combine
import CoreAudio
import Foundation

/// The paired Bluetooth audio devices the panel lists, their battery levels,
/// connect/disconnect actions, and the listening-mode surface for each.
///
/// Devices come from the system's paired-device database (`system_profiler`),
/// not from a BLE scan, so the list matches System Settings ▸ Bluetooth. The
/// same refresh parses battery levels for connected devices.
@MainActor
final class BluetoothDevicesModel: ObservableObject {

    @Published private(set) var devices: [BluetoothDevice] = []
    @Published private(set) var batteryLevels: [String: BluetoothBatteryLevel] = [:]
    @Published private(set) var actionStates: [String: DeviceActionState] = [:]
    @Published private(set) var isReading = false
    @Published private(set) var readFailed = false
    /// The user's chosen device, by normalized address. The menu bar and the
    /// mode controls follow this selection.
    @Published private(set) var selectedAddress: String?

    /// The per-device noise-control surface.
    let listeningModes = BluetoothListeningModeModel()
    /// 耳机连接时长统计（本地持久化）。
    let usage = UsageStatsModel()
    /// 电量变化历史与耗电估算（本地持久化）。
    let batteryHistory = BatteryHistoryModel()

    enum DeviceActionState: Equatable {
        case connecting
        case disconnecting
        case failed
    }

    private let performer: any BluetoothDeviceActionPerforming
    private let connectionEvents: IOBluetoothConnectionEventMonitor
    private var refreshTimer: Timer?
    private var connectionRefreshTask: Task<Void, Never>?
    private var actionClearTasks: [String: Task<Void, Never>] = [:]
    private var cancellables = Set<AnyCancellable>()
    /// Resolved once per report; `primaryDevice` is read on every repaint.
    private var defaultOutputAddress: String?
    /// Battery readings from Edifier's BLE control channel, kept across system
    /// reports so a report without a battery field does not blank the row.
    private var edifierBatteryReadings: [String: Int] = [:]
    /// Per-earbud / case battery from the Xiaomi / Redmi FD2D channel.
    private var redmiBatteryReadings: [String: (left: Int?, right: Int?, caseLevel: Int?)] = [:]

    private static let refreshInterval: TimeInterval = 60

    init(
        performer: any BluetoothDeviceActionPerforming = IOBluetoothDeviceActionPerformer(),
        connectionEvents: IOBluetoothConnectionEventMonitor = IOBluetoothConnectionEventMonitor()
    ) {
        self.performer = performer
        self.connectionEvents = connectionEvents
        // Listening-mode changes must repaint the panel and the menu bar.
        listeningModes.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // Edifier's control channel reports battery alongside its noise mode;
        // fold that reading into the same level map the rows and menu bar use.
        listeningModes.onEdifierBattery = { [weak self] address, percent in
            self?.applyEdifierBattery(percent, forAddress: address)
        }
        listeningModes.onRedmiBattery = { [weak self] address, left, right, caseLevel in
            self?.applyRedmiBattery(
                forAddress: address,
                left: left,
                right: right,
                caseLevel: caseLevel
            )
        }
        // 使用统计变化时同步刷新主窗口里的统计卡片。
        usage.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        batteryHistory.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // A device connecting or leaving updates the list immediately instead of
        // waiting for the safety-net poll.
        connectionEvents.start { [weak self] in
            Task { @MainActor in self?.scheduleConnectionRefresh() }
        }
        start()
    }

    // MARK: - Lifecycle

    func start() {
        refresh()
        guard refreshTimer == nil else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: Self.refreshInterval, repeats: true) {
            [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func shutdown() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        connectionRefreshTask?.cancel()
        connectionRefreshTask = nil
        connectionEvents.stop()
        for task in actionClearTasks.values { task.cancel() }
        actionClearTasks.removeAll()
        listeningModes.shutdown()
        usage.shutdown()
        batteryHistory.shutdown()
    }

    // MARK: - Reading

    /// Debug probe for the Edifier BLE link, driven by `BUDSBRIDGE_EDIFIER_PROBE=1`.
    func probeEdifier() {
        Task { [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await self.listeningModes.probeEdifier()
                print("EDIFIER 探测成功：模式=\(snapshot.state.mode) "
                      + "电量=\(snapshot.battery.map { "\($0)%" } ?? "未读到") "
                      + "情景=\(snapshot.eq?.displayName ?? "未读到")")
            } catch {
                print("EDIFIER 探测失败：\(error)")
            }
            fflush(stdout)
        }
    }

    /// Debug: connect or disconnect the single Edifier device, driven by
    /// `BUDSBRIDGE_EDIFIER_CONNECT=1|0`.
    func debugSetEdifierConnected(_ connected: Bool) {
        guard let device = devices.first(where: \.isEdifierAudio) else {
            print("EDIFIER 调试：设备列表中未找到漫步者")
            fflush(stdout)
            return
        }
        guard device.isConnected != connected else {
            print("EDIFIER 调试：已处于\(connected ? "连接" : "断开")状态")
            fflush(stdout)
            return
        }
        print("EDIFIER 调试：\(connected ? "连接" : "断开") \(device.name)")
        fflush(stdout)
        toggleConnection(device)
    }

    /// Debug: set the Edifier noise mode, driven by `BUDSBRIDGE_EDIFIER_SET=<1|2|3>`.
    func debugSetEdifierMode(_ raw: UInt8) {
        guard let mode = EdifierNoiseMode(rawValue: raw) else {
            print("EDIFIER 调试：无效模式 \(raw)")
            fflush(stdout)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let before = try await self.listeningModes.probeEdifierState()
                print("EDIFIER 调试：设置前 \(before.mode)")
                let after = try await self.listeningModes.probeEdifierSetMode(mode)
                print("EDIFIER 调试：设置后 \(after.mode)（目标 \(mode)）")
            } catch {
                print("EDIFIER 调试：失败 \(error)")
            }
            fflush(stdout)
        }
    }

    /// Debug: verify the Edifier 5-second mode cooldown, driven by
    /// `BUDSBRIDGE_EDIFIER_COOLDOWN_TEST=1`.
    func debugTestEdifierCooldown() {
        guard let device = devices.first(where: { $0.isEdifierAudio && $0.isConnected }) else {
            print("EDIFIER 冷却测试：未找到已连接的漫步者")
            fflush(stdout)
            return
        }
        select(device)
        Task { [weak self] in
            guard let self else { return }
            var initial: BluetoothListeningModePresentation?
            for _ in 0..<40 {
                initial = self.listeningModes.presentation(for: device)
                if initial != nil { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard let initial else {
                print("EDIFIER 冷却测试：未取得降噪控制")
                fflush(stdout)
                return
            }
            let original = initial.selectedMode
            let first = initial.availableModes.first { $0 != original } ?? .transparency
            print("EDIFIER 冷却测试：当前 \(original?.displayName ?? "?")，切换到 \(first.displayName)")
            fflush(stdout)
            self.listeningModes.setMode(first, for: device)

            try? await Task.sleep(for: .milliseconds(1200))
            let second = initial.availableModes.first { $0 != first } ?? .noiseCancellation
            print("EDIFIER 冷却测试：1.2 秒内尝试切到 \(second.displayName)（应被冷却阻止）")
            fflush(stdout)
            self.listeningModes.setMode(second, for: device)

            try? await Task.sleep(for: .milliseconds(600))
            let observed = self.listeningModes.presentation(for: device)?.selectedMode
            print("EDIFIER 冷却测试：应为 \(first.displayName)，实际 \(observed?.displayName ?? "?")")
            fflush(stdout)

            guard let original else { return }
            try? await Task.sleep(for: .seconds(4))
            print("EDIFIER 冷却测试：冷却结束，恢复 \(original.displayName)")
            fflush(stdout)
            self.listeningModes.setMode(original, for: device)
        }
    }

    /// Debug: set the Edifier EQ preset, driven by `BUDSBRIDGE_EDIFIER_EQ=<0|1|2|3>`.
    func debugSetEdifierEq(_ raw: UInt8) {
        guard let mode = EdifierEqMode(rawValue: raw) else {
            print("EDIFIER 情景模式：无效模式 \(raw)")
            fflush(stdout)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let before = try await self.listeningModes.probeEdifierEq()
                print("EDIFIER 情景模式：设置前 \(before.displayName)")
                let after = try await self.listeningModes.probeEdifierSetEq(mode)
                print("EDIFIER 情景模式：设置后 \(after.displayName)（目标 \(mode.displayName)）")
            } catch {
                print("EDIFIER 情景模式：失败 \(error)")
            }
            fflush(stdout)
        }
    }

    /// Debug: connect or disconnect the Redmi / Xiaomi device, driven by
    /// `BUDSBRIDGE_REDMI_CONNECT=1|0`.
    func debugSetRedmiConnected(_ connected: Bool) {
        guard let device = devices.first(where: \.isRedmiAudio) else {
            print("REDMI 调试：设备列表中未找到 Redmi / Xiaomi")
            fflush(stdout)
            return
        }
        guard device.isConnected != connected else {
            print("REDMI 调试：已处于\(connected ? "连接" : "断开")状态")
            fflush(stdout)
            return
        }
        print("REDMI 调试：\(connected ? "连接" : "断开") \(device.name)")
        fflush(stdout)
        toggleConnection(device)
    }

    /// Debug: read noise + EQ + battery from the connected Redmi device.
    func debugProbeRedmi() {
        guard let device = devices.first(where: { $0.isRedmiAudio && $0.isConnected }) else {
            print("REDMI 调试：未找到已连接的 Redmi / Xiaomi")
            fflush(stdout)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await self.listeningModes.probeRedmi(
                    address: device.normalizedAddress,
                    configs: RedmiModelCatalog.statusReadList(for: device.name)
                )
                let eqName = snapshot.eqProfile.flatMap { RedmiModelCatalog.presetNames[$0] }
                    ?? snapshot.eqProfile.map { "\($0)" }
                    ?? "未读到"
                print("REDMI 探测成功：模式=\(snapshot.mode) EQ=\(eqName) "
                      + "左=\(snapshot.left.map(String.init) ?? "-") "
                      + "右=\(snapshot.right.map(String.init) ?? "-") "
                      + "仓=\(snapshot.caseBattery.map(String.init) ?? "-")")
                let ids = snapshot.configs.keys.sorted()
                    .map { String(format: "%04X", $0) }
                    .joined(separator: ",")
                let spatial = snapshot.spatialBits.map { String(format: "%02X", $0) } ?? "-"
                print("REDMI 详情：配置项=[\(ids)] 佩戴检测=\(snapshot.wearDetect.map(String.init) ?? "-") "
                      + "热词=\(snapshot.hotword.map(String.init) ?? "-") "
                      + "固件=\(snapshot.firmware ?? "-") "
                      + "ANC档=\(snapshot.ancLevel.map(String.init) ?? "-") "
                      + "通透档=\(snapshot.transparencyLevel.map(String.init) ?? "-") "
                      + "自适应降噪=\(snapshot.adaptiveAnc) 空间音频=\(spatial) "
                      + "场景=\(snapshot.scene) 手势=\(snapshot.gestures.count)")
            } catch {
                print("REDMI 探测失败：\(error)")
            }
            fflush(stdout)
        }
    }

    /// Debug: set a Redmi EQ preset, driven by `BUDSBRIDGE_REDMI_EQ=<id>`.
    func debugSetRedmiEq(_ profile: UInt8) {
        guard let device = devices.first(where: { $0.isRedmiAudio && $0.isConnected }) else {
            print("REDMI 情景模式：未找到已连接的 Redmi / Xiaomi")
            fflush(stdout)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let before = try await self.listeningModes.probeRedmi(
                    address: device.normalizedAddress
                )
                let beforeName = before.eqProfile.flatMap { RedmiModelCatalog.presetNames[$0] }
                    ?? "未读到"
                print("REDMI 情景模式：设置前 \(beforeName)")
                let after = try await self.listeningModes.probeRedmiSetEq(
                    profile,
                    address: device.normalizedAddress
                )
                let afterName = RedmiModelCatalog.presetNames[after] ?? "\(after)"
                print("REDMI 情景模式：设置后 \(afterName)")
            } catch {
                print("REDMI 情景模式：失败 \(error)")
            }
            fflush(stdout)
        }
    }

    func refresh() {
        guard !isReading else { return }
        isReading = true
        DispatchQueue.global(qos: .utility).async {
            let report = BluetoothSystemProfiler.read()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isReading = false
                guard let report else {
                    self.readFailed = true
                    return
                }
                self.readFailed = false
                let ordered = Self.ordered(report.devices)
                self.devices = ordered
                // Keep the Edifier BLE battery reading across reports; drop it
                // once the device is no longer connected.
                let connectedAddresses = Set(ordered.filter(\.isConnected).map(\.normalizedAddress))
                self.edifierBatteryReadings = self.edifierBatteryReadings.filter {
                    connectedAddresses.contains($0.key)
                }
                self.redmiBatteryReadings = self.redmiBatteryReadings.filter {
                    connectedAddresses.contains($0.key)
                }
                var levels = report.batteryLevels
                for (address, percent) in self.edifierBatteryReadings {
                    let existing = levels[address]
                    let deviceID = ordered.first(where: { $0.normalizedAddress == address })?.id
                        ?? address
                    levels[address] = BluetoothBatteryLevel(
                        deviceAddress: existing?.deviceAddress ?? deviceID,
                        main: percent,
                        left: existing?.left,
                        right: existing?.right,
                        caseLevel: existing?.caseLevel
                    )
                }
                for (address, reading) in self.redmiBatteryReadings {
                    let existing = levels[address]
                    let deviceID = ordered.first(where: { $0.normalizedAddress == address })?.id
                        ?? address
                    levels[address] = BluetoothBatteryLevel(
                        deviceAddress: existing?.deviceAddress ?? deviceID,
                        main: existing?.main,
                        left: reading.left ?? existing?.left,
                        right: reading.right ?? existing?.right,
                        caseLevel: reading.caseLevel ?? existing?.caseLevel
                    )
                }
                self.batteryLevels = levels
                self.defaultOutputAddress = Self.readDefaultOutputBluetoothAddress()
                self.usage.reconcile(devices: self.devices)
                self.batteryHistory.record(devices: ordered, levels: levels)
                self.listeningModes.refresh(devices: self.devices)
                self.logReport()
            }
        }
    }

    private static func ordered(_ devices: [BluetoothDevice]) -> [BluetoothDevice] {
        devices.sorted { lhs, rhs in
            if lhs.isConnected != rhs.isConnected { return lhs.isConnected }
            if lhs.isAirPods != rhs.isAirPods { return lhs.isAirPods }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static let verbose = ProcessInfo.processInfo.environment["BUDSBRIDGE_VERBOSE"] == "1"

    private func logReport() {
        guard Self.verbose else { return }
        let names = devices
            .map { "\($0.name)\($0.isConnected ? "(已连接)" : "(未连接)")" }
            .joined(separator: "，")
        let levels = batteryLevels
            .map { "\($0.key)=\($0.value.summary ?? "-")" }
            .sorted()
            .joined(separator: "；")
        print("蓝牙设备：\(names.isEmpty ? "无" : names)  电量：\(levels.isEmpty ? "无" : levels)")
        fflush(stdout)
    }

    // MARK: - Selection

    /// The device the menu bar and mode controls follow.
    ///
    /// The user's selection wins while it is connected; otherwise the current
    /// default audio output wins; otherwise the first connected device.
    var primaryDevice: BluetoothDevice? {
        if let selectedAddress,
           let device = devices.first(where: {
               $0.normalizedAddress == selectedAddress && $0.isConnected
           }) {
            return device
        }
        if let defaultAddress = defaultOutputAddress,
           let device = devices.first(where: {
               $0.normalizedAddress == defaultAddress && $0.isConnected
           }) {
            return device
        }
        return devices.first(where: \.isConnected)
    }

    func batteryLevel(for device: BluetoothDevice) -> BluetoothBatteryLevel? {
        batteryLevels[device.normalizedAddress]
    }

    var primaryBatteryLevel: BluetoothBatteryLevel? {
        primaryDevice.flatMap { batteryLevel(for: $0) }
    }

    /// Folds an Edifier BLE battery reading into the published level map.
    /// Only the single-channel `main` level is replaced; any per-earbud or case
    /// channels a system report supplied are kept.
    private func applyEdifierBattery(_ percent: Int, forAddress address: String) {
        guard (0...100).contains(percent),
              let device = devices.first(where: { $0.normalizedAddress == address }) else { return }
        let existing = batteryLevels[address]
        let updated = BluetoothBatteryLevel(
            deviceAddress: existing?.deviceAddress ?? device.id,
            main: percent,
            left: existing?.left,
            right: existing?.right,
            caseLevel: existing?.caseLevel
        )
        guard updated != existing else { return }
        edifierBatteryReadings[address] = percent
        batteryLevels[address] = updated
        batteryHistory.record(device: device, level: updated)
        if Self.verbose {
            print("EDIFIER 电量：\(address) = \(percent)%")
            fflush(stdout)
        }
    }

    /// Folds the per-earbud / case battery from the Xiaomi / Redmi control
    /// channel into the published level map.
    private func applyRedmiBattery(
        forAddress address: String,
        left: Int?,
        right: Int?,
        caseLevel: Int?
    ) {
        guard left != nil || right != nil || caseLevel != nil,
              let device = devices.first(where: { $0.normalizedAddress == address }) else { return }
        redmiBatteryReadings[address] = (left: left, right: right, caseLevel: caseLevel)
        let existing = batteryLevels[address]
        let updated = BluetoothBatteryLevel(
            deviceAddress: existing?.deviceAddress ?? device.id,
            main: existing?.main,
            left: left ?? existing?.left,
            right: right ?? existing?.right,
            caseLevel: caseLevel ?? existing?.caseLevel
        )
        guard updated != existing else { return }
        batteryLevels[address] = updated
        batteryHistory.record(device: device, level: updated)
        if Self.verbose {
            print("REDMI 电量：\(address) 左=\(left.map(String.init) ?? "-") "
                  + "右=\(right.map(String.init) ?? "-") 仓=\(caseLevel.map(String.init) ?? "-")")
            fflush(stdout)
        }
    }

    func select(_ device: BluetoothDevice) {
        guard device.isConnected else { return }
        selectedAddress = device.normalizedAddress
    }

    func isPrimary(_ device: BluetoothDevice) -> Bool {
        primaryDevice?.normalizedAddress == device.normalizedAddress
    }

    // MARK: - Connect / disconnect

    var isBusy: Bool { !actionStates.isEmpty }

    func actionState(for device: BluetoothDevice) -> DeviceActionState? {
        actionStates[device.normalizedAddress]
    }

    func toggleConnection(_ device: BluetoothDevice) {
        let address = device.normalizedAddress
        let target = !device.isConnected
        actionStates[address] = target ? .connecting : .disconnecting

        performer.setConnected(target, forAddress: device.id) { [weak self] accepted in
            Task { @MainActor in
                guard let self else { return }
                if Self.verbose {
                    print("蓝牙动作：\(target ? "连接" : "断开") \(device.name) → "
                          + (accepted ? "已接受" : "失败"))
                    fflush(stdout)
                }
                if accepted {
                    self.actionStates[address] = nil
                } else {
                    self.usage.recordConnectionFailure(device: device)
                    self.reportFailure(address: address)
                }
                // The link settles a moment after the request returns; read
                // once soon and once after the page timeout.
                self.scheduleRefresh(after: 0.8)
                self.scheduleRefresh(after: 2.5)
            }
        }
    }

    private func reportFailure(address: String) {
        actionStates[address] = .failed
        actionClearTasks[address]?.cancel()
        actionClearTasks[address] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            self.actionStates[address] = nil
            self.actionClearTasks[address] = nil
        }
    }

    private func scheduleRefresh(after seconds: Double) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.refresh()
        }
    }

    /// Coalesces the burst of connect/disconnect notifications one link change
    /// produces into a single read.
    private func scheduleConnectionRefresh() {
        connectionRefreshTask?.cancel()
        connectionRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, !Task.isCancelled else { return }
            self.refresh()
        }
    }

    // MARK: - Default output

    /// The Bluetooth address of the current default output device, when the
    /// user is listening through a Bluetooth endpoint.
    private static func readDefaultOutputBluetoothAddress() -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: AudioObjectPropertyScope(kAudioObjectPropertyScopeGlobal),
            mElement: AudioObjectPropertyElement(kAudioObjectPropertyElementMain)
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil, &size, &deviceID
        ) == noErr, deviceID != kAudioObjectUnknown else { return nil }

        var uidAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: AudioObjectPropertyScope(kAudioObjectPropertyScopeGlobal),
            mElement: AudioObjectPropertyElement(kAudioObjectPropertyElementMain)
        )
        var uid: CFString?
        var uidSize = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(deviceID, &uidAddress, 0, nil, &uidSize, &uid) == noErr,
              let uid else { return nil }
        return HuaweiAudioEndpointMatcher.bluetoothAddress(in: uid as String)
    }
}
