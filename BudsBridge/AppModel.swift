import AppKit
import Combine
import Foundation
import SwiftUI

/// 持久化的应用偏好键。
enum AppPreferenceKey {
    static let showInDock = "showInDock"
    static let launchWithMainWindow = "launchWithMainWindow"
    static let developerMode = "developerMode"
    static let appearance = "appearance"
    static let autoRecordUsage = "autoRecordUsage"
    static let saveUsageHistory = "saveUsageHistory"
    static let compactDeviceName = "compactDeviceName"
    static let menuBarIconOnly = "menuBarIconOnly"
}

enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum MainRoute: Hashable, Sendable {
    case overview
    case device(String)
    case statistics
    case debug
    case settings
}

@MainActor
final class AppRouter: ObservableObject {
    @Published var route: MainRoute = .overview
}

struct LogLine: Identifiable {
    let id = UUID()
    let time: String
    let text: String
    let hex: String?
    let outgoing: Bool
}

/// 一个统一的情景模式 / EQ 选项，供面板与主窗口共用。
struct EqOption: Identifiable, Equatable, Hashable {
    let id: UInt8
    let name: String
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
    /// 是否在 Dock 中显示图标。默认关闭，保持纯菜单栏应用。
    @Published var showInDock = UserDefaults.standard.bool(forKey: AppPreferenceKey.showInDock)
    /// 启动时是否直接打开主窗口。默认关闭，即静默启动。
    @Published var launchWithMainWindow = UserDefaults.standard.bool(forKey: AppPreferenceKey.launchWithMainWindow)
    /// 是否显示调试台等开发者内容。
    @Published var developerMode = UserDefaults.standard.bool(forKey: AppPreferenceKey.developerMode)
    /// 外观偏好：跟随系统 / 浅色 / 深色。
    @Published var appearance = AppAppearance(
        rawValue: UserDefaults.standard.string(forKey: AppPreferenceKey.appearance) ?? ""
    ) ?? .system
    /// 是否自动记录使用时长与电量历史。
    @Published var autoRecordUsage =
        (UserDefaults.standard.object(forKey: AppPreferenceKey.autoRecordUsage) as? Bool) ?? true
    /// 是否把历史记录写入磁盘。
    @Published var saveUsageHistory =
        (UserDefaults.standard.object(forKey: AppPreferenceKey.saveUsageHistory) as? Bool) ?? true
    /// 面板标题是否使用紧凑设备名（去掉空格并调整大小写）。默认关闭，保持原样。
    @Published var compactDeviceName =
        UserDefaults.standard.bool(forKey: AppPreferenceKey.compactDeviceName)
    /// 菜单栏是否只显示耳机图标、隐藏电量文字。默认关闭。
    @Published var menuBarIconOnly =
        UserDefaults.standard.bool(forKey: AppPreferenceKey.menuBarIconOnly)

    /// 主窗口导航状态。
    let router = AppRouter()

    /// 由 StatusBarController 注入：打开 SwiftUI 主窗口。
    var openMainWindow: (() -> Void)?

    /// 所有已配对的蓝牙耳机（AirPods / HUAWEI / Redmi / OPPO / 其他），以及
    /// 它们的电量、连接状态与降噪控制。vivo 耳机同时走 GAIA 会话。
    let bluetooth = BluetoothDevicesModel()

    /// Sparkle 自动更新。默认从 GitHub Releases 的 appcast 检查。
    let updater = UpdaterModel()

    /// 小组件数据桥：汇总当前状态写入共享快照。
    private(set) var widgetBridge: WidgetBridge?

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

        router.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        updater.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        bluetooth.usage.setTrackingEnabled(autoRecordUsage)
        bluetooth.usage.persistenceEnabled = saveUsageHistory
        bluetooth.batteryHistory.setTrackingEnabled(autoRecordUsage)
        bluetooth.batteryHistory.persistenceEnabled = saveUsageHistory

        // 必须在这里启动，不能放在 SwiftUI 视图的 onAppear：
        // 下拉面板的内容视图只有用户点开时才创建，那样不点开就永远不连接，
        // 状态栏也就一直是「—」。
        start()

        widgetBridge = WidgetBridge(model: self)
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

    /// 状态栏面板的原生选择控件：直接选择模式（包括关闭）。
    func setPrimaryListeningMode(_ mode: BluetoothListeningMode) {
        if let primary = bluetooth.primaryDevice {
            setListeningMode(mode, for: primary)
        } else if state.isReady, let vivoMode = mode.vivoNoiseMode {
            setNoise(vivoMode)
        }
    }

    /// 指定设备的聆听模式状态；vivo 使用 GAIA 状态，其他品牌使用统一控制层。
    func listeningModePresentation(for device: BluetoothDevice) -> BluetoothListeningModePresentation? {        if device.isVivoAudio, state.isReady {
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
        return bluetooth.listeningModes.presentation(for: device)
    }

    /// 直接选择聆听模式（包括“关闭”），供设备详情页的原生选择控件使用。
    func setListeningMode(_ mode: BluetoothListeningMode, for device: BluetoothDevice) {
        if device.isVivoAudio, state.isReady, let vivoMode = mode.vivoNoiseMode {
            setNoise(vivoMode)
        } else {
            bluetooth.listeningModes.setModeDirectly(
                mode,
                forAddress: device.normalizedAddress
            )
        }
    }

    /// 漫步者耳机切换模式后的冷却截止时间；冷却期间模式按钮不可点击。
    var primaryModeCooldownUntil: Date? {
        guard let primary = bluetooth.primaryDevice else { return nil }
        return bluetooth.listeningModes.cooldownDeadline(for: primary)
    }

    // MARK: - 情景模式（EQ）

    func eqOptions(for device: BluetoothDevice) -> [EqOption] {
        if device.isEdifierAudio {
            return EdifierEqMode.allCases.map {
                EqOption(id: $0.rawValue, name: $0.displayName)
            }
        }
        if device.isRedmiAudio {
            return RedmiModelCatalog.presets(for: device.name).map {
                EqOption(id: $0.id, name: $0.name)
            }
        }
        return []
    }

    func eqSelection(for device: BluetoothDevice) -> UInt8? {
        if device.isEdifierAudio {
            return bluetooth.listeningModes.edifierEqMode(for: device)?.rawValue
        }
        if device.isRedmiAudio {
            return bluetooth.listeningModes.redmiEqMode(for: device)
        }
        return nil
    }

    func eqPending(for device: BluetoothDevice) -> UInt8? {
        if device.isEdifierAudio {
            return bluetooth.listeningModes.edifierEqPending(for: device)?.rawValue
        }
        if device.isRedmiAudio {
            return bluetooth.listeningModes.redmiEqPending(for: device)
        }
        return nil
    }

    func setEqOption(_ id: UInt8, for device: BluetoothDevice) {
        if device.isEdifierAudio, let mode = EdifierEqMode(rawValue: id) {
            bluetooth.listeningModes.setEdifierEqMode(mode, for: device)
        } else if device.isRedmiAudio {
            bluetooth.listeningModes.setRedmiEqProfile(id, for: device)
        }
    }

    var primaryEqOptions: [EqOption] {
        bluetooth.primaryDevice.map { eqOptions(for: $0) } ?? []
    }

    var hasPrimaryEq: Bool { !primaryEqOptions.isEmpty }

    var primaryEqSelection: UInt8? {
        bluetooth.primaryDevice.flatMap { eqSelection(for: $0) }
    }

    var primaryEqPendingSelection: UInt8? {
        bluetooth.primaryDevice.flatMap { eqPending(for: $0) }
    }

    func setPrimaryEqOption(_ id: UInt8) {
        guard let primary = bluetooth.primaryDevice else { return }
        setEqOption(id, for: primary)
    }

    // MARK: - 小米 / Redmi 扩展控制

    func redmiDetails(for device: BluetoothDevice) -> RedmiSnapshot? {
        bluetooth.listeningModes.redmiDetails(for: device)
    }

    func isRedmiConfigPending(_ id: UInt16, for device: BluetoothDevice) -> Bool {
        bluetooth.listeningModes.isRedmiConfigPending(id, for: device)
    }

    func isRedmiVendorPending(
        _ type: RedmiConfig.VendorType,
        for device: BluetoothDevice
    ) -> Bool {
        bluetooth.listeningModes.isRedmiVendorPending(type, for: device)
    }

    func isRedmiFinding(_ device: BluetoothDevice) -> Bool {
        bluetooth.listeningModes.isRedmiFinding(device)
    }

    func setRedmiConfig(_ id: UInt16, value: [UInt8], for device: BluetoothDevice) {
        bluetooth.listeningModes.setRedmiConfig(id, value: value, for: device)
    }

    func setRedmiAncLevel(_ level: UInt8, for device: BluetoothDevice) {
        bluetooth.listeningModes.setRedmiAncLevel(level, for: device)
    }

    func setRedmiVendor(
        _ type: RedmiConfig.VendorType,
        value: UInt8,
        for device: BluetoothDevice
    ) {
        bluetooth.listeningModes.setRedmiVendor(type, value: value, for: device)
    }

    func toggleRedmiFind(for device: BluetoothDevice) {
        bluetooth.listeningModes.toggleRedmiFind(for: device)
    }

    func redmiAncLevelMax(for device: BluetoothDevice) -> Int {
        RedmiModelCatalog.ancLevelMax(for: device.name)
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

    /// 面板标题用的设备名；设置中开启「紧凑设备名」时去掉空格并调整大小写。
    var shortDeviceName: String {
        if let primary = bluetooth.primaryDevice {
            return compactDeviceName ? compactName(primary.name) : primary.name
        }
        if case .ready(let raw) = state {
            return compactDeviceName ? compactName(raw) : raw
        }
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
        loadLocalControllerMacIfNeeded()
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

    /// 调试：连接 / 断开 Redmi / Xiaomi 耳机。
    func debugSetRedmiConnected(_ connected: Bool) {
        bluetooth.debugSetRedmiConnected(connected)
    }

    /// 调试：读取 Redmi 的降噪、EQ 与电量。
    func debugProbeRedmi() {
        bluetooth.debugProbeRedmi()
    }

    /// 调试：设置 Redmi 情景模式。
    func debugSetRedmiEq(_ profile: UInt8) {
        bluetooth.debugSetRedmiEq(profile)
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

    // MARK: - 启动与外观设置

    /// 切换是否在 Dock 中显示图标，并立即应用激活策略。
    func setShowInDock(_ value: Bool) {
        guard showInDock != value else { return }
        showInDock = value
        UserDefaults.standard.set(value, forKey: AppPreferenceKey.showInDock)
        applyActivationPolicy()
    }

    /// 切换启动时是否直接显示主窗口（关闭即静默启动）。
    func setLaunchWithMainWindow(_ value: Bool) {
        guard launchWithMainWindow != value else { return }
        launchWithMainWindow = value
        UserDefaults.standard.set(value, forKey: AppPreferenceKey.launchWithMainWindow)
    }

    /// 按当前设置应用激活策略：regular 显示 Dock 图标，accessory 不显示。
    func applyActivationPolicy() {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
    }

    // MARK: - 导航与统计偏好

    /// 从菜单栏面板 / 菜单打开主窗口并切换到指定页面。
    func showRoute(_ route: MainRoute) {
        navigate(to: route)
        openMainWindow?()
    }

    /// 只切换主窗口内部页面，不主动打开窗口。
    func navigate(to route: MainRoute) {
        router.route = (route == .debug && !developerMode) ? .overview : route
    }

    func setDeveloperMode(_ value: Bool) {
        guard developerMode != value else { return }
        developerMode = value
        UserDefaults.standard.set(value, forKey: AppPreferenceKey.developerMode)
        if !value, router.route == .debug {
            router.route = .overview
        }
    }

    func setAppearance(_ value: AppAppearance) {
        guard appearance != value else { return }
        appearance = value
        UserDefaults.standard.set(value.rawValue, forKey: AppPreferenceKey.appearance)
        applyAppearance()
    }

    func applyAppearance() {
        NSApp.appearance = appearance.nsAppearance
    }

    func setCompactDeviceName(_ value: Bool) {
        guard compactDeviceName != value else { return }
        compactDeviceName = value
        UserDefaults.standard.set(value, forKey: AppPreferenceKey.compactDeviceName)
    }

    func setMenuBarIconOnly(_ value: Bool) {
        guard menuBarIconOnly != value else { return }
        menuBarIconOnly = value
        UserDefaults.standard.set(value, forKey: AppPreferenceKey.menuBarIconOnly)
    }

    func setAutoRecordUsage(_ value: Bool) {
        guard autoRecordUsage != value else { return }
        autoRecordUsage = value
        UserDefaults.standard.set(value, forKey: AppPreferenceKey.autoRecordUsage)
        bluetooth.usage.setTrackingEnabled(value)
        bluetooth.batteryHistory.setTrackingEnabled(value)
    }

    func setSaveUsageHistory(_ value: Bool) {
        guard saveUsageHistory != value else { return }
        saveUsageHistory = value
        UserDefaults.standard.set(value, forKey: AppPreferenceKey.saveUsageHistory)
        bluetooth.usage.persistenceEnabled = value
        bluetooth.batteryHistory.persistenceEnabled = value
    }

    func clearStatistics() {
        bluetooth.usage.clearAll()
        bluetooth.batteryHistory.clearAll()
    }

    func clearDebugLog() {
        logLines.removeAll()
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
        guard let localControllerMac else { return false }
        return device.macAddress.caseInsensitiveCompare(localControllerMac) == .orderedSame
    }

    /// 本机蓝牙控制器地址，用于识别设备表里的「自己」。
    /// 启动时在后台读取一次；不能在视图更新期间同步运行 system_profiler，
    /// 否则 waitUntilExit() 会重入 RunLoop，触发 SwiftUI AttributeGraph 崩溃。
    @Published private(set) var localControllerMac: String?
    private var localControllerMacTask: Task<Void, Never>?

    private func loadLocalControllerMacIfNeeded() {
        guard localControllerMac == nil, localControllerMacTask == nil else { return }
        localControllerMacTask = Task { [weak self] in
            let mac = await Task.detached(priority: .utility) {
                Self.readLocalControllerMac()
            }.value
            guard let self, !Task.isCancelled else { return }
            self.localControllerMac = mac
            self.localControllerMacTask = nil
        }
    }

    nonisolated private static func readLocalControllerMac() -> String? {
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
        widgetBridge?.flush()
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
