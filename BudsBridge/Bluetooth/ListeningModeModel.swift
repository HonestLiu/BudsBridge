import Combine
import CoreAudio
import Foundation

/// The listening-mode (noise control) surface, unified across device families.
///
/// Three backends sit behind one presentation model:
///
/// - AirPods (and other Apple audio devices) expose `lstm`/`lsms` through
///   CoreAudio's private properties, read and written through `BluetoothListeningModeHAL`.
/// - HUAWEI FreeBuds drive noise control over a vendor SPP channel.
/// - Redmi / Xiaomi and OPPO / OnePlus / realme each speak their own vendor SPP
///   protocol, ported from the reverse-engineered implementations.
///
/// The UI only ever reads `BluetoothListeningModePresentation` keyed by the
/// normalized Bluetooth address; it never touches CoreAudio or RFCOMM.
@MainActor
final class BluetoothListeningModeModel: ObservableObject {

    @Published private(set) var presentations: [String: BluetoothListeningModePresentation] = [:]

    /// Edifier headsets cannot switch noise modes rapidly: after one switch the
    /// model keeps every mode button for that device disabled for a few seconds.
    /// Keyed by normalized Bluetooth address; only Edifier addresses appear.
    @Published private(set) var cooldowns: [String: Date] = [:]
    private var cooldownTasks: [String: Task<Void, Never>] = [:]
    private static let edifierCooldown: TimeInterval = 5

    /// The EQ / scenario preset each Edifier reports, keyed by address.
    @Published private(set) var edifierEq: [String: EdifierEqMode] = [:]
    /// The preset an in-flight EQ write is heading for, keyed by address.
    @Published private(set) var edifierEqChanging: [String: EdifierEqMode] = [:]

    /// The EQ / 情景模式 preset each Xiaomi / Redmi device reports.
    @Published private(set) var redmiEq: [String: UInt8] = [:]
    /// The preset an in-flight Redmi EQ write is heading for.
    @Published private(set) var redmiEqChanging: [String: UInt8] = [:]

    /// The extended Xiaomi settings snapshot (config records, wear / hotword,
    /// firmware) keyed by address.
    @Published private(set) var redmiDetails: [String: RedmiSnapshot] = [:]
    /// Config ids with a write in flight, keyed by address.
    @Published private(set) var redmiPendingConfigs: [String: Set<UInt16>] = [:]
    /// Vendor TLV types with a write in flight, keyed by address.
    @Published private(set) var redmiVendorPending: [String: Set<UInt8>] = [:]
    /// Addresses currently ringing the find-my-earbuds chime.
    @Published private(set) var redmiFinding: Set<String> = []

    /// Reports per-earbud / case battery read from the Redmi control channel.
    var onRedmiBattery: ((String, Int?, Int?, Int?) -> Void)?

    private enum VendorKind: Equatable {
        case huawei
        case redmi
        case oppo
        case edifier
    }

    private let hal: BluetoothListeningModeHAL
    private let endpointProvider: any CoreAudioBluetoothEndpointProviding
    private let huaweiTransport: HuaweiRFCOMMTransport
    private let redmiTransport: RedmiRFCOMMTransport
    private let oppoTransport: OppoRFCOMMTransport
    private let edifierTransport: EdifierBLETransport

    /// Reports the battery read alongside an Edifier state snapshot, keyed by
    /// normalized Bluetooth address.
    var onEdifierBattery: ((String, Int) -> Void)?

    /// How each address's vendor control is backed.
    private var vendorKinds: [String: VendorKind] = [:]
    /// The CoreAudio endpoint an AirPods control writes to.
    private var airPodsEndpoints: [String: AudioDeviceID] = [:]
    /// When each vendor control was last read, to avoid re-opening a session on
    /// every refresh.
    private var lastVendorRead: [String: Date] = [:]
    private var refreshTasks: [String: Task<Void, Never>] = [:]
    private var changeTasks: [String: Task<Void, Never>] = [:]
    private var failureTasks: [String: Task<Void, Never>] = [:]
    /// Debounced detail refreshes triggered by device pushes.
    private var redmiPushTasks: [String: Task<Void, Never>] = [:]
    /// The display name of each Redmi control, for model-gated config reads.
    private var redmiDeviceNames: [String: String] = [:]
    /// Addresses injected by `BUDSBRIDGE_REDMI_MOCK`, kept alive while disconnected.
    private var debugPinnedAddresses: Set<String> = []

    private static let vendorReadThrottle: TimeInterval = 10
    private static let failureVisibleDuration: Duration = .seconds(2)
    private static let verbose = ProcessInfo.processInfo.environment["BUDSBRIDGE_VERBOSE"] == "1"

    init(
        hal: BluetoothListeningModeHAL = BluetoothListeningModeHAL(),
        endpointProvider: any CoreAudioBluetoothEndpointProviding = CoreAudioBluetoothListeningModeEndpointProvider(),
        huaweiTransport: HuaweiRFCOMMTransport = HuaweiRFCOMMTransport(),
        redmiTransport: RedmiRFCOMMTransport = RedmiRFCOMMTransport(),
        oppoTransport: OppoRFCOMMTransport = OppoRFCOMMTransport(),
        edifierTransport: EdifierBLETransport = EdifierBLETransport()
    ) {
        self.hal = hal
        self.endpointProvider = endpointProvider
        self.huaweiTransport = huaweiTransport
        self.redmiTransport = redmiTransport
        self.oppoTransport = oppoTransport
        self.edifierTransport = edifierTransport

        redmiTransport.onRedmiStateChange = { [weak self] address in
            Task { @MainActor [weak self] in
                self?.redmiStateDidChange(at: address)
            }
        }
    }

    // MARK: - Queries

    func presentation(for device: BluetoothDevice) -> BluetoothListeningModePresentation? {
        presentations[device.normalizedAddress]
    }

    /// Debug probe: talks to the Edifier BLE control link even when no paired
    /// Edifier is currently connected. Used by `BUDSBRIDGE_EDIFIER_PROBE=1`.
    func probeEdifier() async throws -> EdifierSnapshot {
        try await edifierTransport.snapshot()
    }

    /// Debug probe: reads / writes the Edifier mode without the UI.
    func probeEdifierState() async throws -> EdifierNoiseState {
        try await edifierTransport.state()
    }

    func probeEdifierSetMode(_ mode: EdifierNoiseMode) async throws -> EdifierNoiseState {
        try await edifierTransport.setMode(mode)
    }

    /// Debug probe: reads / writes the Edifier EQ preset without the UI.
    func probeEdifierEq() async throws -> EdifierEqMode {
        try await edifierTransport.readEqMode()
    }

    func probeEdifierSetEq(_ mode: EdifierEqMode) async throws -> EdifierEqMode {
        try await edifierTransport.setEqMode(mode)
    }

    /// Debug probe: a full Xiaomi / Redmi snapshot without the UI.
    func probeRedmi(
        address: String,
        configs: [UInt16] = RedmiConfig.statusReadList
    ) async throws -> RedmiSnapshot {
        try await redmiTransport.snapshot(address: address, configs: configs)
    }

    func probeRedmiSetEq(_ profile: UInt8, address: String) async throws -> UInt8 {
        try await redmiTransport.setEqProfile(profile, address: address)
    }

    /// Debug: fills plausible Redmi details so the extended UI can be previewed
    /// without a live connection (`BUDSBRIDGE_REDMI_MOCK=1`).
    func debugInjectRedmiSnapshot(for device: BluetoothDevice) {
        let address = device.normalizedAddress
        guard !address.isEmpty else { return }
        debugPinnedAddresses.insert(address)
        vendorKinds[address] = .redmi
        redmiDeviceNames[address] = device.name
        presentations[address] = BluetoothListeningModePresentation(
            availableModes: [.noiseCancellation, .transparency, .off],
            selectedMode: .noiseCancellation
        )
        redmiDetails[address] = RedmiSnapshot(
            mode: .cancellation,
            eqProfile: 1,
            left: 88,
            right: 86,
            caseBattery: 92,
            configs: [
                RedmiConfig.gestures: [
                    1, 1, 1,
                    2, 2, 3,
                    3, 6, 6,
                    5, 5, 4,
                ],
                RedmiConfig.autoAnswer: [1],
                RedmiConfig.dualDevice: [1],
                RedmiConfig.eqProfile: [1],
                RedmiConfig.ancCycle: [1],
                RedmiConfig.noiseLevel: [RedmiNoiseMode.cancellation.rawValue, 4],
                RedmiConfig.smartPause: [1, RedmiSmartPause.seconds10.rawValue],
                RedmiConfig.spatialRead: [
                    RedmiSpatialAudio.enabled
                        | RedmiSpatialAudio.headTracking
                        | 0x02,
                ],
                RedmiConfig.adaptiveAnc: [1],
                RedmiConfig.adaptiveSense: [1],
                RedmiConfig.latency: [1],
                RedmiConfig.scene: [1, 3],
                RedmiConfig.spatialNotify: [0],
                RedmiConfig.personalizedAnc: [1],
                RedmiConfig.adaptiveVolume: [1],
            ],
            wearDetect: true,
            hotword: true,
            firmware: "1.0.9"
        )
    }

    func presentation(forAddress address: String) -> BluetoothListeningModePresentation? {
        presentations[BluetoothBatteryReader.normalizedAddress(address)]
    }

    /// When this device may switch noise mode again, or `nil` when it has no
    /// cooldown in effect.
    func cooldownDeadline(for device: BluetoothDevice) -> Date? {
        cooldowns[device.normalizedAddress]
    }

    func isCoolingDown(address: String) -> Bool {
        guard let deadline = cooldowns[BluetoothBatteryReader.normalizedAddress(address)] else {
            return false
        }
        return deadline > Date()
    }

    private func startEdifierCooldown(address: String) {
        let deadline = Date().addingTimeInterval(Self.edifierCooldown)
        cooldowns[address] = deadline
        if Self.verbose {
            print("EDIFIER 冷却：\(address) 5 秒内禁止切换")
            fflush(stdout)
        }
        cooldownTasks[address]?.cancel()
        cooldownTasks[address] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.edifierCooldown))
            guard let self, !Task.isCancelled,
                  self.cooldowns[address] == deadline else { return }
            self.cooldowns[address] = nil
            self.cooldownTasks[address] = nil
            if Self.verbose {
                print("EDIFIER 冷却结束：\(address)")
                fflush(stdout)
            }
        }
    }

    private func clearCooldown(for address: String) {
        cooldownTasks[address]?.cancel()
        cooldownTasks[address] = nil
        if cooldowns[address] != nil {
            cooldowns[address] = nil
        }
    }

    // MARK: - Edifier EQ / 情景模式

    func edifierEqMode(for device: BluetoothDevice) -> EdifierEqMode? {
        edifierEq[device.normalizedAddress]
    }

    func edifierEqPending(for device: BluetoothDevice) -> EdifierEqMode? {
        edifierEqChanging[device.normalizedAddress]
    }

    /// Writes an EQ preset for an Edifier device and publishes the preset the
    /// device reads back. Only one EQ write per device may be in flight.
    func setEdifierEqMode(_ mode: EdifierEqMode, for device: BluetoothDevice) {
        let address = device.normalizedAddress
        guard vendorKinds[address] == .edifier,
              edifierEq[address] != mode,
              edifierEqChanging[address] == nil else { return }

        let previous = edifierEq[address]
        edifierEqChanging[address] = mode
        Task { [weak self] in
            guard let self else { return }
            do {
                let confirmed = try await self.edifierTransport.setEqMode(mode)
                self.edifierEq[address] = confirmed
            } catch {
                self.edifierEq[address] = previous
            }
            self.edifierEqChanging[address] = nil
        }
    }

    // MARK: - Xiaomi / Redmi EQ / 情景模式

    func redmiEqMode(for device: BluetoothDevice) -> UInt8? {
        redmiEq[device.normalizedAddress]
    }

    func redmiEqPending(for device: BluetoothDevice) -> UInt8? {
        redmiEqChanging[device.normalizedAddress]
    }

    /// Writes an EQ preset for a Xiaomi / Redmi device and publishes the preset
    /// the device reads back. Only one EQ write per device may be in flight.
    func setRedmiEqProfile(_ profile: UInt8, for device: BluetoothDevice) {
        let address = device.normalizedAddress
        guard vendorKinds[address] == .redmi,
              redmiEq[address] != profile,
              redmiEqChanging[address] == nil else { return }

        let previous = redmiEq[address]
        redmiEqChanging[address] = profile
        // A panel-open refresh may still be reading; drop its stale result.
        refreshTasks[address]?.cancel()
        refreshTasks[address] = nil
        Task { [weak self, transport = self.redmiTransport] in
            guard let self else { return }
            do {
                let confirmed = try await transport.setEqProfile(profile, address: address)
                self.redmiEq[address] = confirmed
                if confirmed != profile {
                    self.presentations[address] = self.presentations[address]?.settledAfterFailure()
                }
            } catch {
                self.redmiEq[address] = previous
            }
            self.redmiEqChanging[address] = nil
        }
    }

    // MARK: - Xiaomi / Redmi 扩展设置

    func redmiDetails(for device: BluetoothDevice) -> RedmiSnapshot? {
        redmiDetails[device.normalizedAddress]
    }

    func isRedmiConfigPending(_ id: UInt16, for device: BluetoothDevice) -> Bool {
        redmiPendingConfigs[device.normalizedAddress]?.contains(id) == true
    }

    func isRedmiVendorPending(_ type: RedmiConfig.VendorType, for device: BluetoothDevice) -> Bool {
        redmiVendorPending[device.normalizedAddress]?.contains(type.rawValue) == true
    }

    func isRedmiFinding(_ device: BluetoothDevice) -> Bool {
        redmiFinding.contains(device.normalizedAddress)
    }

    /// Writes one config record with an optimistic UI update and a real-device
    /// read-back confirmation. A device that rejects the write restores the
    /// previous value.
    func setRedmiConfig(_ id: UInt16, value: [UInt8], for device: BluetoothDevice) {
        let address = device.normalizedAddress
        guard vendorKinds[address] == .redmi,
              redmiDetails[address]?.configs[id] != value,
              redmiPendingConfigs[address]?.contains(id) != true else { return }

        let previous = redmiDetails[address]?.configs[id]
        let previousSpatial = redmiDetails[address]?.configs[RedmiConfig.spatialRead]
        if var details = redmiDetails[address] {
            details.configs[id] = value
            if id == RedmiConfig.noiseLevel, let raw = value.first,
               let mode = RedmiNoiseMode(rawValue: raw) {
                details.mode = mode
            }
            // 0x1E mirrors the bitmap written through 0x1D.
            if id == RedmiConfig.spatialWrite {
                details.configs[RedmiConfig.spatialRead] = value
            }
            redmiDetails[address] = details
        }
        redmiPendingConfigs[address, default: []].insert(id)
        // A panel-open refresh may still be reading; drop its stale result.
        refreshTasks[address]?.cancel()
        refreshTasks[address] = nil
        Task { [weak self, transport = self.redmiTransport] in
            guard let self else { return }
            do {
                let confirmed = try await transport.setConfig(
                    id,
                    value: value,
                    readBack: id == RedmiConfig.spatialWrite ? RedmiConfig.spatialRead : nil,
                    address: address
                )
                if var details = self.redmiDetails[address] {
                    details.configs[id] = confirmed
                    if id == RedmiConfig.spatialWrite {
                        details.configs[RedmiConfig.spatialRead] = confirmed
                    }
                    if id == RedmiConfig.noiseLevel, let raw = confirmed.first,
                       let mode = RedmiNoiseMode(rawValue: raw) {
                        details.mode = mode
                        self.publishRedmiMode(mode, at: address)
                    }
                    self.redmiDetails[address] = details
                }
            } catch {
                if var details = self.redmiDetails[address] {
                    details.configs[id] = previous
                    if id == RedmiConfig.spatialWrite {
                        details.configs[RedmiConfig.spatialRead] = previousSpatial
                    }
                    self.redmiDetails[address] = details
                }
            }
            self.redmiPendingConfigs[address]?.remove(id)
            if self.redmiPendingConfigs[address]?.isEmpty == true {
                self.redmiPendingConfigs[address] = nil
            }
        }
    }

    /// Sets a manual ANC depth. Adaptive ANC would override the depth, so it is
    /// switched off first, mirroring the reference implementation's sequence.
    func setRedmiAncLevel(_ level: UInt8, for device: BluetoothDevice) {
        let address = device.normalizedAddress
        guard vendorKinds[address] == .redmi,
              redmiPendingConfigs[address]?.contains(RedmiConfig.noiseLevel) != true else {
            return
        }

        let previousNoise = redmiDetails[address]?.configs[RedmiConfig.noiseLevel]
        let previousAdaptive = redmiDetails[address]?.configs[RedmiConfig.adaptiveAnc]
        if var details = redmiDetails[address] {
            details.configs[RedmiConfig.adaptiveAnc] = [0]
            details.configs[RedmiConfig.noiseLevel] = [
                RedmiNoiseMode.cancellation.rawValue, level,
            ]
            details.mode = .cancellation
            redmiDetails[address] = details
        }
        redmiPendingConfigs[address, default: []].formUnion([
            RedmiConfig.adaptiveAnc, RedmiConfig.noiseLevel,
        ])
        // A panel-open refresh may still be reading; drop its stale result.
        refreshTasks[address]?.cancel()
        refreshTasks[address] = nil
        Task { [weak self, transport = self.redmiTransport] in
            guard let self else { return }
            do {
                _ = try await transport.setConfig(
                    RedmiConfig.adaptiveAnc,
                    value: [0],
                    address: address
                )
                let confirmed = try await transport.setConfig(
                    RedmiConfig.noiseLevel,
                    value: [RedmiNoiseMode.cancellation.rawValue, level],
                    address: address
                )
                if var details = self.redmiDetails[address] {
                    details.configs[RedmiConfig.noiseLevel] = confirmed
                    if let raw = confirmed.first, let mode = RedmiNoiseMode(rawValue: raw) {
                        details.mode = mode
                        self.publishRedmiMode(mode, at: address)
                    }
                    self.redmiDetails[address] = details
                }
            } catch {
                if var details = self.redmiDetails[address] {
                    if let previousNoise {
                        details.configs[RedmiConfig.noiseLevel] = previousNoise
                    }
                    if let previousAdaptive {
                        details.configs[RedmiConfig.adaptiveAnc] = previousAdaptive
                    }
                    self.redmiDetails[address] = details
                }
            }
            self.redmiPendingConfigs[address]?.subtract([
                RedmiConfig.adaptiveAnc, RedmiConfig.noiseLevel,
            ])
            if self.redmiPendingConfigs[address]?.isEmpty == true {
                self.redmiPendingConfigs[address] = nil
            }
        }
    }

    /// Writes a vendor TLV toggle (wear detection, hotword, …) and refreshes
    /// the run-info state the device reports afterwards.
    func setRedmiVendor(_ type: RedmiConfig.VendorType, value: UInt8, for device: BluetoothDevice) {
        let address = device.normalizedAddress
        guard vendorKinds[address] == .redmi,
              redmiVendorPending[address]?.contains(type.rawValue) != true else { return }

        let previousWear = redmiDetails[address]?.wearDetect
        let previousHotword = redmiDetails[address]?.hotword
        if var details = redmiDetails[address] {
            switch type {
            case .wearDetect: details.wearDetect = value == 0
            case .hotword: details.hotword = value == 1
            case .noiseMode: break
            }
            redmiDetails[address] = details
        }
        redmiVendorPending[address, default: []].insert(type.rawValue)
        Task { [weak self, transport = self.redmiTransport] in
            guard let self else { return }
            do {
                let runtime = try await transport.setVendor(type, value: value, address: address)
                if var details = self.redmiDetails[address] {
                    if let wear = runtime.wearDetect { details.wearDetect = wear }
                    if let hotword = runtime.hotword { details.hotword = hotword }
                    self.redmiDetails[address] = details
                }
            } catch {
                if var details = self.redmiDetails[address] {
                    details.wearDetect = previousWear
                    details.hotword = previousHotword
                    self.redmiDetails[address] = details
                }
            }
            self.redmiVendorPending[address]?.remove(type.rawValue)
            if self.redmiVendorPending[address]?.isEmpty == true {
                self.redmiVendorPending[address] = nil
            }
        }
    }

    /// Starts or stops the find-my-earbuds chime. The buds stop on their own
    /// after a short while, so this is a plain toggle rather than a hold.
    func toggleRedmiFind(for device: BluetoothDevice) {
        let address = device.normalizedAddress
        guard vendorKinds[address] == .redmi else { return }
        let ringing = !redmiFinding.contains(address)
        if ringing {
            redmiFinding.insert(address)
        } else {
            redmiFinding.remove(address)
        }
        Task { [weak self, transport = self.redmiTransport] in
            do {
                try await transport.find(ringing, address: address)
                guard ringing else { return }
                // The chime stops on its own; reflect that in the UI.
                try? await Task.sleep(for: .seconds(25))
                await MainActor.run {
                    self?.redmiFinding.remove(address)
                }
            } catch {
                await MainActor.run {
                    if ringing {
                        self?.redmiFinding.remove(address)
                    }
                }
            }
        }
    }

    private func redmiStateDidChange(at address: String) {
        guard vendorKinds[address] == .redmi else { return }
        if let runtime = redmiTransport.runtimeState(address: address) {
            mergeRedmiRuntime(runtime, at: address)
        }
        redmiPushTasks[address]?.cancel()
        redmiPushTasks[address] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, !Task.isCancelled else { return }
            await self.refreshRedmiDetails(at: address)
        }
    }

    private func refreshRedmiDetails(at address: String) async {
        guard vendorKinds[address] == .redmi,
              redmiEqChanging[address] == nil,
              redmiPendingConfigs[address]?.isEmpty != false,
              redmiVendorPending[address]?.isEmpty != false else { return }
        let ids = RedmiModelCatalog.statusReadList(for: redmiDeviceNames[address])
        do {
            let snapshot = try await redmiTransport.snapshot(address: address, configs: ids)
            guard !Task.isCancelled, vendorKinds[address] == .redmi else { return }
            applyRedmiSnapshot(snapshot, at: address)
        } catch {
            // Keep the last known values through a transient read failure.
        }
    }

    /// Folds an in-memory runtime state into the published snapshot without a
    /// channel round-trip. Used for pushes while a detail refresh runs.
    private func mergeRedmiRuntime(_ runtime: RedmiRuntimeState, at address: String) {
        guard var details = redmiDetails[address] else { return }
        if let mode = runtime.mode {
            details.mode = mode
            publishRedmiMode(mode, at: address)
        }
        if let wear = runtime.wearDetect { details.wearDetect = wear }
        if let hotword = runtime.hotword { details.hotword = hotword }
        if let firmware = runtime.firmware { details.firmware = firmware }
        let pending = redmiPendingConfigs[address] ?? []
        for (id, value) in runtime.configs where !pending.contains(id) {
            if id == RedmiConfig.spatialRead,
               pending.contains(RedmiConfig.spatialWrite) {
                continue
            }
            details.configs[id] = value
        }
        redmiDetails[address] = details
    }

    private func applyRedmiSnapshot(_ snapshot: RedmiSnapshot, at address: String) {
        var merged = snapshot
        // Preserve values headed for the device until their write confirms.
        if let pending = redmiPendingConfigs[address], !pending.isEmpty,
           let existing = redmiDetails[address] {
            for id in pending {
                if let value = existing.configs[id] {
                    merged.configs[id] = value
                }
            }
            if pending.contains(RedmiConfig.spatialWrite),
               let bits = existing.configs[RedmiConfig.spatialRead] {
                merged.configs[RedmiConfig.spatialRead] = bits
            }
        }
        redmiDetails[address] = merged
        if let eq = snapshot.eqProfile, redmiEqChanging[address] == nil {
            redmiEq[address] = eq
        }
        publishRedmiMode(snapshot.mode, at: address)
    }

    private func publishRedmiMode(_ mode: RedmiNoiseMode, at address: String) {
        guard presentations[address]?.isChanging != true else { return }
        presentations[address] = BluetoothListeningModePresentation(
            availableModes: RedmiNoiseState.selectableListeningModes,
            selectedMode: mode.listeningMode
        )
    }

    // MARK: - Discovery

    func refresh(devices: [BluetoothDevice]) {
        let connected = devices.filter(\.isConnected)
        let eligible = Set(connected.map(\.normalizedAddress))
            .union(debugPinnedAddresses)

        // Drop anything that disconnected or stopped being drivable.
        let tracked = Set(presentations.keys)
            .union(vendorKinds.keys)
            .union(redmiDetails.keys)
            .union(redmiEq.keys)
            .union(redmiFinding)
        for address in tracked where !eligible.contains(address) {
            cancelTasks(for: address)
            clearCooldown(for: address)
            edifierEq[address] = nil
            edifierEqChanging[address] = nil
            redmiEq[address] = nil
            redmiEqChanging[address] = nil
            redmiDetails[address] = nil
            redmiPendingConfigs[address] = nil
            redmiVendorPending[address] = nil
            redmiFinding.remove(address)
            redmiPushTasks[address]?.cancel()
            redmiPushTasks[address] = nil
            redmiDeviceNames[address] = nil
            if vendorKinds[address] == .edifier {
                edifierTransport.close()
            }
            presentations[address] = nil
            vendorKinds[address] = nil
            airPodsEndpoints[address] = nil
            lastVendorRead[address] = nil
            redmiTransport.close(address: address)
            oppoTransport.close(address: address)
        }

        refreshAirPods(devices: connected)
        refreshVendors(devices: connected)

        // A device that is still connected but no longer resolves to a control
        // (an AirPods endpoint that went away) must not keep a stale control.
        for address in presentations.keys where eligible.contains(address) {
            if vendorKinds[address] == nil, airPodsEndpoints[address] == nil {
                cancelTasks(for: address)
                presentations[address] = nil
            }
        }
    }

    private func refreshAirPods(devices: [BluetoothDevice]) {
        let eligible = devices.filter {
            $0.isAirPods && !$0.isHuaweiAudio && !$0.isRedmiAudio && !$0.isOppoAudio
        }
        guard !eligible.isEmpty else { return }

        let endpoints = endpointProvider.discoverEndpoints(using: hal)
        var resolved: [String: AudioDeviceID] = [:]
        for device in eligible {
            let address = device.normalizedAddress
            guard !address.isEmpty else { continue }
            guard let endpointID = BluetoothListeningModeEndpointMapper.endpointID(
                forNormalizedAddress: address,
                connectedEligibleAirPodsCount: eligible.count,
                in: endpoints
            ),
                let endpoint = endpoints.first(where: { $0.audioDeviceID == endpointID }),
                endpoint.capability.isControllable else {
                continue
            }
            resolved[address] = endpointID
            vendorKinds[address] = nil
            // A write owns the presentation until its read-back settles.
            if presentations[address]?.isChanging == true { continue }
            presentations[address] = BluetoothListeningModePresentation(capability: endpoint.capability)
        }

        // Forget endpoints that disappeared, so their control does not linger.
        let eligibleAddresses = Set(eligible.map(\.normalizedAddress))
        for address in airPodsEndpoints.keys where eligibleAddresses.contains(address) && resolved[address] == nil {
            airPodsEndpoints[address] = nil
            if vendorKinds[address] == nil {
                presentations[address] = nil
            }
        }
        airPodsEndpoints.merge(resolved) { _, new in new }
    }

    private func refreshVendors(devices: [BluetoothDevice]) {
        // Edifier's BLE control link advertises as "EDIFIER BLE" and carries no
        // address, so the transport cannot tell two Edifier headsets apart. The
        // control is only offered when exactly one is connected.
        let connectedEdifiers = devices.filter(\.isEdifierAudio).count

        for device in devices {
            guard let kind = vendorKind(for: device) else { continue }
            if kind == .edifier, connectedEdifiers != 1 { continue }
            let address = device.normalizedAddress
            guard !address.isEmpty else { continue }
            vendorKinds[address] = kind
            airPodsEndpoints[address] = nil
            if kind == .redmi {
                redmiDeviceNames[address] = device.name
                // A refresh must not race an in-flight Redmi write.
                if redmiEqChanging[address] != nil
                    || redmiPendingConfigs[address]?.isEmpty == false
                    || redmiVendorPending[address]?.isEmpty == false {
                    continue
                }
            }

            // A write owns the presentation until its read-back settles, and a
            // read already in flight must not be stacked.
            if presentations[address]?.isChanging == true { continue }
            if refreshTasks[address] != nil { continue }
            if let last = lastVendorRead[address],
               Date().timeIntervalSince(last) < Self.vendorReadThrottle,
               presentations[address] != nil {
                continue
            }

            refreshTasks[address] = Task { [weak self] in
                guard let self else { return }
                defer {
                    self.refreshTasks[address] = nil
                    self.lastVendorRead[address] = Date()
                }
                do {
                    let state = try await self.readState(kind: kind, address: address, device: device)
                    guard !Task.isCancelled,
                          self.vendorKinds[address] != nil,
                          self.presentations[address]?.isChanging != true else { return }
                    self.presentations[address] = BluetoothListeningModePresentation(
                        availableModes: state.modes,
                        selectedMode: state.selected
                    )
                    if let battery = state.battery {
                        self.onEdifierBattery?(address, battery)
                    }
                    if let eq = state.eq {
                        self.edifierEq[address] = eq
                        if Self.verbose {
                            print("EDIFIER 情景模式：当前 \(eq.displayName)")
                            fflush(stdout)
                        }
                    }
                    if let eq = state.redmiEq {
                        self.redmiEq[address] = eq
                        if Self.verbose {
                            print("REDMI 情景模式：当前 \(RedmiModelCatalog.presetNames[eq] ?? "\(eq)")")
                            fflush(stdout)
                        }
                    }
                    if let snapshot = state.redmiSnapshot {
                        self.applyRedmiSnapshot(snapshot, at: address)
                    }
                    if let battery = state.redmiBattery {
                        self.onRedmiBattery?(
                            address,
                            battery.left,
                            battery.right,
                            battery.caseLevel
                        )
                    }
                    if Self.verbose {
                        print("降噪(\(kind))：\(address) 当前 \(state.selected?.displayName ?? "未知")"
                              + " 可用 \(state.modes.map(\.displayName).joined(separator: "/"))")
                        fflush(stdout)
                    }
                } catch {
                    // A device that never answers fails closed: draw no control
                    // rather than buttons that write into the void. A control
                    // already on screen is kept through a transient read error.
                    guard !Task.isCancelled,
                          self.presentations[address]?.isChanging != true else { return }
                }
            }
        }
    }

    private func vendorKind(for device: BluetoothDevice) -> VendorKind? {
        if device.isHuaweiAudio { return .huawei }
        if device.isRedmiAudio { return .redmi }
        if device.isOppoAudio { return .oppo }
        if device.isEdifierAudio { return .edifier }
        return nil
    }

    private struct VendorState {
        let modes: [BluetoothListeningMode]
        let selected: BluetoothListeningMode?
        var battery: Int? = nil
        var eq: EdifierEqMode? = nil
        var redmiEq: UInt8? = nil
        var redmiBattery: (left: Int?, right: Int?, caseLevel: Int?)? = nil
        var redmiSnapshot: RedmiSnapshot? = nil
    }

    private func readState(
        kind: VendorKind,
        address: String,
        device: BluetoothDevice
    ) async throws -> VendorState {
        switch kind {
        case .huawei:
            let state = try await huaweiTransport.state(address: address)
            return VendorState(
                modes: HuaweiNoiseState.selectableListeningModes,
                selected: state.listeningMode
            )
        case .redmi:
            let snapshot = try await redmiTransport.snapshot(
                address: address,
                configs: RedmiModelCatalog.statusReadList(for: device.name)
            )
            return VendorState(
                modes: RedmiNoiseState.selectableListeningModes,
                selected: snapshot.mode.listeningMode,
                redmiEq: snapshot.eqProfile,
                redmiBattery: (
                    left: snapshot.left,
                    right: snapshot.right,
                    caseLevel: snapshot.caseBattery
                ),
                redmiSnapshot: snapshot
            )
        case .oppo:
            let state = try await oppoTransport.state(address: address)
            return VendorState(
                modes: OppoNoiseState.selectableListeningModes,
                selected: state.listeningMode
            )
        case .edifier:
            let snapshot = try await edifierTransport.snapshot()
            return VendorState(
                modes: EdifierNoiseState.selectableListeningModes,
                selected: snapshot.state.listeningMode,
                battery: snapshot.battery,
                eq: snapshot.eq
            )
        }
    }

    // MARK: - Writing

    func setMode(_ mode: BluetoothListeningMode, for device: BluetoothDevice) {
        setMode(mode, forAddress: device.normalizedAddress)
    }

    func setMode(_ mode: BluetoothListeningMode, forAddress address: String) {
        let address = BluetoothBatteryReader.normalizedAddress(address)
        if let endpointID = airPodsEndpoints[address] {
            setAirPodsMode(mode, address: address, endpointID: endpointID)
        } else if let kind = vendorKinds[address] {
            setVendorMode(mode, address: address, kind: kind)
        }
    }

    /// 直接选择聆听模式（设备详情页的原生选择控件）。
    ///
    /// 与胶囊按钮的“再次点击当前模式 = 关闭”不同，直接选择只切换到目标模式；
    /// 选择“关闭”是显式操作。
    func setModeDirectly(_ mode: BluetoothListeningMode, forAddress address: String) {
        let address = BluetoothBatteryReader.normalizedAddress(address)
        if let endpointID = airPodsEndpoints[address] {
            setAirPodsMode(mode, address: address, endpointID: endpointID, direct: true)
        } else if let kind = vendorKinds[address] {
            setVendorMode(mode, address: address, kind: kind, direct: true)
        }
    }

    private func setAirPodsMode(
        _ mode: BluetoothListeningMode,
        address: String,
        endpointID: AudioDeviceID,
        direct: Bool = false
    ) {
        guard var presentation = presentations[address],
              !presentation.isChanging else { return }
        guard direct
            ? (mode == .off || presentation.availableModes.contains(mode))
            : presentation.availableModes.contains(mode) else { return }
        // Re-tapping the selected mode turns noise control off.
        let target = direct ? mode : presentation.requestedMode(forTapped: mode)
        guard target != presentation.selectedMode else { return }

        presentation = presentation.changing(to: target)
        presentations[address] = presentation
        changeTasks[address]?.cancel()
        changeTasks[address] = Task { [weak self, hal = self.hal] in
            let result = await hal.setMode(target, for: endpointID)
            guard let self, !Task.isCancelled else { return }
            self.changeTasks[address] = nil
            switch result {
            case .confirmed(let settled):
                self.presentations[address] = presentation.settled(on: settled)
            case .unconfirmed(let observed):
                self.showFailure(observed, previous: presentation, at: address)
            case .failed:
                let observed = hal.currentMode(for: endpointID).flatMap {
                    presentation.availableModes.contains($0) ? $0 : nil
                }
                self.showFailure(observed, previous: presentation, at: address)
            }
        }
    }

    private func setVendorMode(
        _ mode: BluetoothListeningMode,
        address: String,
        kind: VendorKind,
        direct: Bool = false
    ) {
        guard var presentation = presentations[address],
              presentation.availableModes.contains(mode),
              !presentation.isChanging else { return }
        let target = direct ? mode : presentation.requestedMode(forTapped: mode)
        guard target != presentation.selectedMode else { return }

        // Edifier switches modes slowly; once a switch starts, none of its mode
        // buttons may be tapped again until the cooldown expires.
        if kind == .edifier {
            guard !isCoolingDown(address: address) else { return }
            startEdifierCooldown(address: address)
        }

        // A panel-open refresh may still be reading. Drop its result: without
        // this, a read that started before the tap can land after the change
        // settles and publish the pre-change mode over it.
        refreshTasks[address]?.cancel()
        refreshTasks[address] = nil

        presentation = presentation.changing(to: target)
        presentations[address] = presentation
        changeTasks[address]?.cancel()
        changeTasks[address] = Task { [weak self] in
            guard let self else { return }
            do {
                let observed: BluetoothListeningMode?
                switch kind {
                case .huawei:
                    guard let noiseMode = HuaweiNoiseState.noiseMode(for: target) else { return }
                    observed = try await self.huaweiTransport.setMode(noiseMode, address: address).listeningMode
                case .redmi:
                    guard let noiseMode = redmiMode(for: target) else { return }
                    observed = try await self.redmiTransport.setMode(noiseMode, address: address).listeningMode
                case .oppo:
                    observed = try await self.oppoTransport.setMode(target, address: address).listeningMode
                case .edifier:
                    guard let noiseMode = EdifierNoiseState.noiseMode(for: target) else { return }
                    observed = try await self.edifierTransport.setMode(noiseMode).listeningMode
                }
                guard !Task.isCancelled else { return }
                self.changeTasks[address] = nil
                if observed == target {
                    self.presentations[address] = presentation.settled(on: target)
                } else {
                    self.showFailure(observed, previous: presentation, at: address)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.changeTasks[address] = nil
                self.showFailure(presentation.selectedMode, previous: presentation, at: address)
            }
        }
    }

    /// Marks the control failed at the observed mode for a moment, then returns
    /// to idle so the row does not stay stuck.
    private func showFailure(
        _ observed: BluetoothListeningMode?,
        previous: BluetoothListeningModePresentation,
        at address: String
    ) {
        presentations[address] = BluetoothListeningModePresentation(
            availableModes: previous.availableModes,
            selectedMode: observed,
            actionState: .failed
        )
        failureTasks[address]?.cancel()
        failureTasks[address] = Task { [weak self] in
            try? await Task.sleep(for: Self.failureVisibleDuration)
            guard let self, !Task.isCancelled,
                  case .failed = self.presentations[address]?.actionState else { return }
            self.presentations[address] = self.presentations[address]?.settledAfterFailure()
            self.failureTasks[address] = nil
        }
    }

    // MARK: - Teardown

    /// Stops panel-scoped work but keeps the vendor sessions warm.
    func stop() {
        for task in refreshTasks.values { task.cancel() }
        refreshTasks.removeAll()
        for task in changeTasks.values { task.cancel() }
        changeTasks.removeAll()
        for task in failureTasks.values { task.cancel() }
        failureTasks.removeAll()
        presentations = [:]
        vendorKinds = [:]
        airPodsEndpoints = [:]
        lastVendorRead = [:]
        for task in cooldownTasks.values { task.cancel() }
        cooldownTasks.removeAll()
        cooldowns = [:]
        edifierEq = [:]
        edifierEqChanging = [:]
        redmiEq = [:]
        redmiEqChanging = [:]
        redmiDetails = [:]
        redmiPendingConfigs = [:]
        redmiVendorPending = [:]
        redmiFinding = []
        for task in redmiPushTasks.values { task.cancel() }
        redmiPushTasks.removeAll()
        redmiDeviceNames = [:]
        huaweiTransport.closeAll()
        edifierTransport.close()
    }

    /// Full teardown, including the persistent Redmi / OPPO control sessions.
    func shutdown() {
        stop()
        redmiTransport.closeAll()
        oppoTransport.closeAll()
    }

    private func cancelTasks(for address: String) {
        refreshTasks[address]?.cancel()
        refreshTasks[address] = nil
        changeTasks[address]?.cancel()
        changeTasks[address] = nil
        failureTasks[address]?.cancel()
        failureTasks[address] = nil
        redmiPushTasks[address]?.cancel()
        redmiPushTasks[address] = nil
    }
}
