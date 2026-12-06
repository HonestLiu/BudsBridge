import Combine
import Foundation
import SwiftUI

struct LogLine: Identifiable {
    let id = UUID()
    let time: String
    let text: String
    let hex: String?
    let outgoing: Bool
}

@MainActor
final class AppModel: ObservableObject {

    @Published var state: TransportState = .idle
    @Published var battery: BatteryState?
    /// 记住每个部件最后一次的有效读数，并标记是否为实时值。
    /// 断开或某部件无上报时仍能显示旧数字，但会置灰以示区分。
    @Published var batteryCache = BatteryCache()
    @Published var noise: NoiseState?
    @Published var devices: [MultiConnectDevice] = []
    @Published var logLines: [LogLine] = []
    @Published var showDebug = false
    /// 设置降噪后先乐观更新，等确认帧回来再校正。
    @Published var pendingNoiseMode: NoiseMode?
    /// 开机自启状态。面板要据此打勾，所以做成 @Published 而不是每次读系统。
    @Published var launchAtLogin = LoginItem.isEnabled
    @Published var launchAtLoginNeedsApproval = LoginItem.requiresApproval

    /// 由 StatusBarController 注入：打开调试台窗口。
    var openDebugConsole: (() -> Void)?

    /// 所有已配对的蓝牙耳机（AirPods / HUAWEI / Redmi / OPPO / 其他），以及
    /// 它们的电量、连接状态与降噪控制。vivo 耳机同时走 GAIA 会话。
    let bluetooth = BluetoothDevicesModel()

    private var session: EarbudSession?
    private var refreshTimer: Timer?
    private var reconnectTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    init() {
        // 蓝牙设备列表或降噪状态变化时，转发给面板与状态栏。
        bluetooth.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // 必须在这里启动，不能放在 SwiftUI 视图的 onAppear：
        // 下拉面板的内容视图只有用户点开时才创建，那样不点开就永远不连接，
        // 状态栏也就一直是「—」。
        start()
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    // MARK: - 主设备（vivo 或任意蓝牙耳机）

    /// 当前主设备是否由 vivo GAIA 会话驱动。
    ///
    /// 列表里选中了 vivo 耳机（或列表还没读出来但 vivo 已连接）时走 GAIA，
    /// 其余设备走系统电量与各自的降噪通道。
    var usesVivoControls: Bool {
        if let primary = bluetooth.primaryDevice {
            return primary.isVivoAudio && state.isReady
        }
        return state.isReady
    }

    var primaryDisplayName: String { shortDeviceName }

    var primaryIsConnected: Bool {
        if let primary = bluetooth.primaryDevice { return primary.isConnected }
        return state.isReady
    }

    var primaryStatusLabel: String {
        if let primary = bluetooth.primaryDevice {
            return primary.isConnected ? "已连接" : "未连接"
        }
        return state.label
    }

    /// 当前主设备可用的降噪模式；不支持的设备返回 nil。
    var primaryModes: BluetoothListeningModePresentation? {
        if usesVivoControls {
            let action: BluetoothListeningModeActionState
            if let pendingNoiseMode {
                action = .changing(to: pendingNoiseMode.listeningMode)
            } else {
                action = .idle
            }
            return BluetoothListeningModePresentation(
                availableModes: [.noiseCancellation, .off, .transparency],
                selectedMode: effectiveNoiseMode?.listeningMode,
                actionState: action
            )
        }
        guard let primary = bluetooth.primaryDevice else { return nil }
        return bluetooth.listeningModes.presentation(for: primary)
    }

    func setPrimaryMode(_ mode: BluetoothListeningMode) {
        if usesVivoControls, let vivoMode = mode.vivoNoiseMode {
            setNoise(vivoMode)
        } else if let primary = bluetooth.primaryDevice {
            bluetooth.listeningModes.setMode(mode, for: primary)
        }
    }

    /// 漫步者耳机切换模式后的冷却截止时间；冷却期间模式按钮不可点击。
    var primaryModeCooldownUntil: Date? {
        guard let primary = bluetooth.primaryDevice else { return nil }
        return bluetooth.listeningModes.cooldownDeadline(for: primary)
    }

    // MARK: - 漫步者情景模式（EQ）

    /// 当前主设备是否为漫步者耳机。
    var isEdifierPrimary: Bool {
        bluetooth.primaryDevice?.isEdifierAudio == true
    }

    /// 当前主设备的情景模式，读取失败或不是漫步者时为 nil。
    var primaryEqMode: EdifierEqMode? {
        guard let primary = bluetooth.primaryDevice, primary.isEdifierAudio else { return nil }
        return bluetooth.listeningModes.edifierEqMode(for: primary)
    }

    /// 正在写入中的情景模式。
    var primaryEqPending: EdifierEqMode? {
        guard let primary = bluetooth.primaryDevice, primary.isEdifierAudio else { return nil }
        return bluetooth.listeningModes.edifierEqPending(for: primary)
    }

    func setPrimaryEqMode(_ mode: EdifierEqMode) {
        guard let primary = bluetooth.primaryDevice, primary.isEdifierAudio else { return }
        bluetooth.listeningModes.setEdifierEqMode(mode, for: primary)
    }

    // MARK: - 状态栏展示

    /// 菜单栏文字：优先主设备的左右电量，形式如 `L84 R93`。
    var statusText: String {
        if usesVivoControls, let b = battery, let text = vivoStatusText(b) { return text }
        if let level = bluetooth.primaryBatteryLevel, let text = bluetoothStatusText(level) {
            return text
        }
        if state.isReady, let b = battery { return vivoStatusText(b) ?? "—" }
        return "—"
    }

    private func vivoStatusText(_ b: BatteryState) -> String? {
        var parts: [String] = []
        if let l = b.left {
            parts.append("L\(l)" + (b.leftCharging ? "⚡" : ""))
        }
        if let r = b.right {
            parts.append("R\(r)" + (b.rightCharging ? "⚡" : ""))
        }
        if parts.isEmpty, let c = b.caseLevel {
            parts.append("盒\(c)" + (b.caseCharging ? "⚡" : ""))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func bluetoothStatusText(_ level: BluetoothBatteryLevel) -> String? {
        var parts: [String] = []
        if let left = level.left { parts.append("L\(left)") }
        if let right = level.right { parts.append("R\(right)") }
        if parts.isEmpty, let main = level.main { parts.append("\(main)%") }
        if parts.isEmpty, let caseLevel = level.caseLevel { parts.append("盒\(caseLevel)") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    var statusSymbol: String {
        if usesVivoControls { return "airpods.gen3" }
        return bluetooth.primaryDevice?.symbolName ?? "airpods.gen3"
    }

    /// 菜单栏用的紧凑设备名：去掉空格，如 "vivo TWS 5" → "VivoTws5"。
    var shortDeviceName: String {
        if let primary = bluetooth.primaryDevice { return compactName(primary.name) }
        if case .ready(let raw) = state { return compactName(raw) }
        return "BudsBridge"
    }

    private func compactName(_ raw: String) -> String {
        let compact = raw.split(separator: " ").map { seg -> String in
            // 纯数字段保持原样，其余首字母大写、其余小写
            if seg.allSatisfy(\.isNumber) { return String(seg) }
            return seg.prefix(1).uppercased() + seg.dropFirst().lowercased()
        }.joined()
        return compact.isEmpty ? "BudsBridge" : compact
    }

    /// 电量偏低时把菜单栏文字染色提醒。
    var statusIsLow: Bool {
        if usesVivoControls, let level = battery?.lowestLevel {
            return level < 20 && battery?.anyCharging != true
        }
        if let level = bluetooth.primaryBatteryLevel?.lowestLevel { return level < 20 }
        if let level = battery?.lowestLevel { return level < 20 && battery?.anyCharging != true }
        return false
    }

    var deviceTitle: String {
        if let primary = bluetooth.primaryDevice { return primary.name }
        if case .ready(let name) = state { return name }
        return "蓝牙耳机"
    }

    /// 当前应高亮的降噪模式（乐观值优先）。
    var effectiveNoiseMode: NoiseMode? {
        pendingNoiseMode ?? noise?.mode
    }

    // MARK: - 生命周期

    func start() {
        guard session == nil else {
            // 已经建好会话时，start 表示「重新找一次设备」
            session?.start()
            return
        }

        let transport = BLETransport()
        let s = EarbudSession(transport: transport)
        session = s

        s.onStateChange = { [weak self] st in
            Task { @MainActor in
                guard let self else { return }
                self.state = st
                self.append("状态：\(st.label)", hex: nil, outgoing: false)
                if st.isReady {
                    self.session?.refresh()
                    self.startRefreshTimer()
                } else {
                    self.stopRefreshTimer()
                    if case .disconnected = st {
                        self.battery = nil
                        // 缓存里的数值保留（面板仍能显示「上次看到的电量」），
                        // 但全部标记为非实时 → 置灰
                        self.batteryCache.markAllStale()
                        self.devices = []
                        // 菜单栏图标在未连接时是隐藏的，若不自动重连，
                        // 耳机再次连上后图标不会回来，用户也没有入口能操作。
                        self.scheduleReconnect()
                    }
                }
            }
        }

        s.onBattery = { [weak self] b in
            Task { @MainActor in
                self?.battery = b
                self?.batteryCache.update(b)
            }
        }

        s.onNoise = { [weak self] n in
            Task { @MainActor in
                self?.noise = n
                // 确认帧回来后撤销乐观值
                if n.acknowledged || self?.pendingNoiseMode == n.mode {
                    self?.pendingNoiseMode = nil
                }
            }
        }

        s.onDevices = { [weak self] list in
            Task { @MainActor in self?.devices = list }
        }

        s.onLog = { [weak self] msg in
            Task { @MainActor in
                // 会话层用 "▶ " 前缀标记发出的命令；这里剥掉，方向由 outgoing 表达，
                // 否则调试台会出现 "▶ ▶ 握手" 这样的双箭头
                let outgoing = msg.hasPrefix("▶")
                let text = outgoing
                    ? String(msg.dropFirst()).trimmingCharacters(in: .whitespaces)
                    : msg
                self?.append(text, hex: nil, outgoing: outgoing)
            }
        }

        s.onFrame = { [weak self] frame, note in
            Task { @MainActor in
                self?.append(
                    "\(String(format: "%04X", frame.command))  \(note)",
                    hex: frame.hexPayload,
                    outgoing: false
                )
            }
        }

        s.start()
    }

    func refresh() {
        session?.refresh()
        bluetooth.refresh()
    }

    /// 手动触发一次重新连接（面板上的「连接耳机」按钮）。
    func reconnect() {
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        state = .searching
        session?.start()
    }

    /// 调试：直接探测漫步者 BLE 控制通道。
    func probeEdifier() {
        bluetooth.probeEdifier()
    }

    /// 调试：连接 / 断开漫步者耳机。
    func debugSetEdifierConnected(_ connected: Bool) {
        bluetooth.debugSetEdifierConnected(connected)
    }

    /// 调试：设置漫步者降噪模式（1 标准 / 2 降噪 / 3 环境声）。
    func debugSetEdifierMode(_ raw: UInt8) {
        bluetooth.debugSetEdifierMode(raw)
    }

    /// 调试：验证漫步者模式切换的 5 秒冷却。
    func debugTestEdifierCooldown() {
        bluetooth.debugTestEdifierCooldown()
    }

    /// 调试：设置漫步者情景模式（0 经典 / 1 流行 / 2 古典 / 3 摇滚）。
    func debugSetEdifierEq(_ raw: UInt8) {
        bluetooth.debugSetEdifierEq(raw)
    }

    func setNoise(_ mode: NoiseMode) {
        pendingNoiseMode = mode
        session?.setNoiseMode(mode)
        // 稍后回读校正
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.session?.refresh()
        }
    }

    /// 切换开机自启。
    func toggleLaunchAtLogin() {
        if LoginItem.requiresApproval {
            LoginItem.openSystemSettings()
            return
        }
        let result = LoginItem.setEnabled(!LoginItem.isEnabled)
        if !result.ok {
            append("设置开机启动失败：\(result.message ?? "未知错误")", hex: nil, outgoing: false)
        }
        launchAtLogin = LoginItem.isEnabled
        launchAtLoginNeedsApproval = LoginItem.requiresApproval
    }

    /// 切换/断开多连接设备。命令号 `0x014A` 取自官方 APK 反编译。
    func toggleDevice(_ device: MultiConnectDevice) {
        // 当前这台 Mac 自己不允许断开——断了就再也发不出命令了
        if device.isConnected, isSelf(device) {
            append("「\(device.name)」是当前主机，不能断开自己", hex: nil, outgoing: false)
            return
        }
        session?.setDeviceConnected(device, connected: !device.isConnected)
    }

    var canControlDevices: Bool { state.isReady }

    /// 判断某条记录是否就是本机。
    ///
    /// 依据：设备表里本机那条的 MAC 与 Mac 蓝牙控制器地址一致
    /// （实测 `AA:BB:CC:44:55:66` 同时出现在设备表与 `system_profiler` 中）。
    func isSelf(_ device: MultiConnectDevice) -> Bool {
        device.macAddress.caseInsensitiveCompare(localControllerMac ?? "") == .orderedSame
    }

    /// 本机蓝牙控制器地址，用于识别设备表里的「自己」。
    private lazy var localControllerMac: String? = Self.readLocalControllerMac()

    private static func readLocalControllerMac() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard let text = String(data: data, encoding: .utf8) else { return nil }
            // 首个 "Address: XX:XX:.." 是控制器自身地址
            for line in text.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.hasPrefix("Address:") else { continue }
                return t.replacingOccurrences(of: "Address:", with: "")
                    .trimmingCharacters(in: .whitespaces)
                    .uppercased()
            }
        } catch {
            return nil
        }
        return nil
    }

    func sendRaw(hex: String) {
        let compact = hex.replacingOccurrences(of: " ", with: "")
        var bytes: [UInt8] = []
        var i = compact.startIndex
        while i < compact.endIndex,
              let n = compact.index(i, offsetBy: 2, limitedBy: compact.endIndex) {
            guard let b = UInt8(compact[i..<n], radix: 16) else { break }
            bytes.append(b)
            i = n
        }
        guard !bytes.isEmpty else { return }
        append("手动发送", hex: bytes.map { String(format: "%02X", $0) }.joined(separator: " "),
               outgoing: true)
        session?.sendRaw(bytes)
    }

    func quit() {
        shutdown()
        NSApplication.shared.terminate(nil)
    }

    /// 断开蓝牙并停掉定时器。退出前调用，避免留下悬挂的 CoreBluetooth 会话。
    func shutdown() {
        stopRefreshTimer()
        session?.stop()
        bluetooth.shutdown()
    }

    // MARK: - 内部

    /// 断开后周期性重试连接，直到成功。
    ///
    /// 耳机进盒 / 走出范围都会断开，恢复时 CoreBluetooth 不会主动通知，
    /// 必须自己重新 `retrieveConnectedPeripherals` + connect。
    private func scheduleReconnect() {
        guard reconnectTimer == nil else { return }
        reconnectTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.state.isReady {
                    self.reconnectTimer?.invalidate()
                    self.reconnectTimer = nil
                    return
                }
                self.session?.start()
            }
        }
    }

    private func startRefreshTimer() {
        stopRefreshTimer()
        // 电量变化慢，30 秒一次足够，避免频繁唤醒耳机
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.session?.refresh() }
        }
    }

    private func stopRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    /// 设 `BUDSBRIDGE_VERBOSE=1` 时把调试台内容同时打到 stdout，
    /// 便于从终端直接跑可执行文件排查问题。
    private static let verbose = ProcessInfo.processInfo.environment["BUDSBRIDGE_VERBOSE"] == "1"

    private func append(_ text: String, hex: String?, outgoing: Bool) {
        if Self.verbose {
            let arrow = outgoing ? "▶" : "◀"
            print("\(Self.timeFormatter.string(from: Date())) \(arrow) \(text)"
                  + (hex.map { $0.isEmpty ? "" : "  [\($0)]" } ?? ""))
            fflush(stdout)
        }
        logLines.append(
            LogLine(
                time: Self.timeFormatter.string(from: Date()),
                text: text,
                hex: hex,
                outgoing: outgoing
            )
        )
        if logLines.count > 300 {
            logLines.removeFirst(logLines.count - 300)
        }
    }
}
