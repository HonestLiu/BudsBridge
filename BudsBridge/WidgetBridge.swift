import Combine
import Foundation
import WidgetKit

/// 把主应用状态汇总成 `WidgetSnapshot`，写入共享文件并通知 WidgetKit。
///
/// 应用状态变化很频繁（日志、扫描、用量计时），这里用防抖收集后统一落盘，
/// 并对 `reloadAllTimelines()` 做 30 秒节流：小组件不需要秒级刷新，
/// 频繁唤醒扩展反而会被系统限流。
@MainActor
final class WidgetBridge {
    private static let debounceInterval: TimeInterval = 2.5
    private static let reloadInterval: TimeInterval = 30
    /// 连接期间即使没有任何状态变化也定期重写快照。小组件用 updatedAt
    /// 判断快照是否还「活着」，心跳让正常运行的应用永远不会被当成过期；
    /// 顺带触发一次（受节流控制的）刷新，系统唤醒后也能尽快回到真实状态。
    private static let heartbeatInterval: TimeInterval = 5 * 60

    private weak var model: AppModel?
    private var cancellables = Set<AnyCancellable>()
    private var debounceWork: DispatchWorkItem?
    private var pendingReloadWork: DispatchWorkItem?
    private var heartbeatTask: Task<Void, Never>?
    private var lastReload = Date.distantPast
    private var lastSnapshot: WidgetSnapshot?

    init(model: AppModel) {
        self.model = model
        model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.scheduleWrite() }
            .store(in: &cancellables)

        // 启动时先落一份，刚添加的小组件无需等状态变化就能显示数据。
        writeNow(reload: true)

        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.heartbeatInterval * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.heartbeat()
            }
        }
    }

    /// 立即写入快照；`reload` 为真时（按节流）通知 WidgetKit 刷新。
    /// `force` 跳过内容相等检查，只为刷新 updatedAt（心跳使用）。
    func writeNow(reload: Bool, force: Bool = false) {
        guard let model else { return }

        let snapshot = Self.makeSnapshot(from: model)
        guard force else {
            var probe = snapshot
            if let lastSnapshot {
                // updatedAt 不参与「内容是否变化」的判断：数据没变就不重复写盘。
                probe.updatedAt = lastSnapshot.updatedAt
                if probe == lastSnapshot {
                    if reload { requestReload() }
                    return
                }
            }
            WidgetSnapshotStore.write(snapshot)
            lastSnapshot = snapshot
            if reload { requestReload() }
            return
        }

        WidgetSnapshotStore.write(snapshot)
        lastSnapshot = snapshot
    }

    /// 退出前调用：取消待执行任务，把快照里的实时状态清空后再刷新一次。
    /// 应用退出后没人再更新快照，如果保留「已连接 + 电量」，小组件会一直
    /// 显示上一个耳机的状态；这里主动归零，让小组件立即回到未连接形态。
    func flush() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        debounceWork?.cancel()
        debounceWork = nil
        pendingReloadWork?.cancel()
        pendingReloadWork = nil
        lastReload = .distantPast

        guard let model else { return }
        let snapshot = Self.makeSnapshot(from: model).neutralizingLiveState()
        WidgetSnapshotStore.write(snapshot)
        lastSnapshot = snapshot
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - 内部

    private func heartbeat() {
        guard let model, model.primaryIsConnected else { return }
        writeNow(reload: true, force: true)
    }

    private func scheduleWrite() {
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.writeNow(reload: true)
            }
        }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounceInterval, execute: work)
    }

    private func requestReload() {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastReload)
        if elapsed >= Self.reloadInterval {
            lastReload = now
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        guard pendingReloadWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pendingReloadWork = nil
                self.lastReload = Date()
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        pendingReloadWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + (Self.reloadInterval - elapsed),
            execute: work
        )
    }

    // MARK: - 快照构建

    private static func makeSnapshot(from model: AppModel) -> WidgetSnapshot {
        let bluetooth = model.bluetooth

        var channels: [WidgetBatteryChannel] = []
        if model.usesVivoControls, let battery = model.battery {
            channels = vivoChannels(battery)
        }
        if channels.isEmpty, let level = bluetooth.primaryBatteryLevel {
            channels = systemChannels(level)
        }

        let listeningMode = model.primaryModes?.selectedMode.map {
            WidgetListeningMode(title: $0.displayName, symbol: $0.symbolName)
        }

        let devices = bluetooth.devices.prefix(6).map { device -> WidgetDevice in
            // 电量只对已连接设备有意义，断连后系统偶尔仍会回报旧电量，
            // 不能让它停留在小组件的设备列表里。
            let level = device.isConnected ? bluetooth.batteryLevel(for: device) : nil
            return WidgetDevice(
                id: device.normalizedAddress,
                name: device.name,
                symbol: device.symbolName,
                isConnected: device.isConnected,
                isPrimary: bluetooth.isPrimary(device),
                batteryText: level?.summary,
                lowestLevel: level?.lowestLevel
            )
        }

        let usage = bluetooth.usage
        let weekSummary = usage.summary(for: .week)
        let widgetUsage = WidgetUsage(
            todaySeconds: usage.summary(for: .today).totalSeconds,
            weekSeconds: weekSummary.totalSeconds,
            activeSeconds: usage.activeUsages().reduce(0) { $0 + $1.seconds },
            daily: usage.dailyTrend(days: 7).map {
                WidgetDailyUsage(date: $0.date, seconds: $0.seconds)
            },
            deviceUsage: weekSummary.devices
                .filter { $0.seconds > 0 }
                .sorted { $0.seconds > $1.seconds }
                .prefix(4)
                .map {
                    WidgetDeviceUsage(
                        id: $0.deviceKey,
                        name: $0.name,
                        symbol: $0.symbolName,
                        seconds: $0.seconds
                    )
                }
        )

        return WidgetSnapshot(
            deviceName: model.shortDeviceName,
            deviceSymbol: model.statusSymbol,
            isConnected: model.primaryIsConnected,
            channels: channels,
            listeningMode: listeningMode,
            devices: Array(devices),
            usage: widgetUsage
        )
    }

    private static func vivoChannels(_ battery: BatteryState) -> [WidgetBatteryChannel] {
        var result: [WidgetBatteryChannel] = []
        if let left = battery.left {
            result.append(WidgetBatteryChannel(
                kind: .left,
                level: left,
                charging: battery.leftCharging
            ))
        }
        if let right = battery.right {
            result.append(WidgetBatteryChannel(
                kind: .right,
                level: right,
                charging: battery.rightCharging
            ))
        }
        if let caseLevel = battery.caseLevel {
            result.append(WidgetBatteryChannel(
                kind: .caseLevel,
                level: caseLevel,
                charging: battery.caseCharging
            ))
        }
        return result
    }

    private static func systemChannels(
        _ level: BluetoothBatteryLevel
    ) -> [WidgetBatteryChannel] {
        var result: [WidgetBatteryChannel] = []
        if let left = level.left {
            result.append(WidgetBatteryChannel(kind: .left, level: left))
        }
        if let right = level.right {
            result.append(WidgetBatteryChannel(kind: .right, level: right))
        }
        if result.isEmpty, let main = level.main {
            result.append(WidgetBatteryChannel(kind: .main, level: main))
        }
        if let caseLevel = level.caseLevel {
            result.append(WidgetBatteryChannel(kind: .caseLevel, level: caseLevel))
        }
        return result
    }
}
