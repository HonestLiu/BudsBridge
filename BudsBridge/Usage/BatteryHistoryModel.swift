import Combine
import Foundation

enum BatteryChannel: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case main
    case left
    case right
    case caseLevel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .main: return "电量"
        case .left: return "左耳"
        case .right: return "右耳"
        case .caseLevel: return "仓"
        }
    }
}

struct BatterySample: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let deviceKey: String
    let deviceName: String
    let deviceSymbol: String
    let channel: BatteryChannel
    let level: Int
    let timestamp: Date
}

struct BatteryDeviceOption: Identifiable, Equatable, Sendable {
    let deviceKey: String
    let name: String
    let symbolName: String
    let channels: [BatteryChannel]
    var id: String { deviceKey }
}

struct BatteryDrainEstimate: Identifiable, Equatable, Sendable {
    let deviceKey: String
    let deviceName: String
    let deviceSymbol: String
    let channel: BatteryChannel
    let currentLevel: Int?
    let percentPerHour: Double?
    let remainingHours: Double?
    let sampleCount: Int
    var id: String { deviceKey }
}

struct BatteryCycle: Identifiable, Equatable, Sendable {
    let id: UUID
    let deviceKey: String
    let deviceName: String
    let channel: BatteryChannel
    let startedAt: Date
    let endedAt: Date
    let fromLevel: Int
    let toLevel: Int

    var duration: TimeInterval { endedAt.timeIntervalSince(startedAt) }
}

struct BatteryChange: Identifiable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let deviceName: String
    let channel: BatteryChannel
    let fromLevel: Int
    let toLevel: Int
}

/// 电量历史与耗电估算。
///
/// 只记录已连接设备的读数：电量变化时立即采样，长时间不变时每 15 分钟补一个
/// 心跳点。数据保存在本机 Application Support。
@MainActor
final class BatteryHistoryModel: ObservableObject {
    @Published private(set) var samples: [BatterySample] = []

    private struct DeviceAccumulator {
        var name: String
        var symbol: String
        var latest: Date
        var channels: Set<BatteryChannel>
    }

    private struct SampleKey: Hashable {
        let deviceKey: String
        let channel: BatteryChannel
    }

    private var lastSample: [SampleKey: (level: Int, timestamp: Date)] = [:]
    private let fileURL: URL?
    private let saveQueue = DispatchQueue(label: "BudsBridge.BatteryHistory", qos: .utility)
    private static let verbose = ProcessInfo.processInfo.environment["BUDSBRIDGE_VERBOSE"] == "1"
    private(set) var trackingEnabled = true
    var persistenceEnabled = true

    private static let heartbeat: TimeInterval = 15 * 60
    private static let retention: TimeInterval = 365 * 24 * 3600
    private static let maxSamples = 100_000
    private static let fullThreshold = 95
    private static let lowThreshold = 20

    init(fileURL: URL? = BatteryHistoryModel.defaultFileURL()) {
        self.fileURL = fileURL
        load()
    }

    // MARK: - 记录

    func record(devices: [BluetoothDevice], levels: [String: BluetoothBatteryLevel]) {
        guard trackingEnabled else { return }
        var changed = false
        for device in devices where device.isConnected {
            let key = device.normalizedAddress
            guard let level = levels[key] ?? levels[Self.batteryKey(for: device)] else { continue }
            if record(device: device, level: level, save: false) {
                changed = true
            }
        }
        if changed { save() }
    }

    func record(device: BluetoothDevice, level: BluetoothBatteryLevel) {
        guard trackingEnabled, device.isConnected else { return }
        _ = record(device: device, level: level, save: true)
    }

    func setTrackingEnabled(_ enabled: Bool) {
        trackingEnabled = enabled
    }

    func clearAll() {
        saveQueue.sync {}
        samples.removeAll()
        lastSample.removeAll()
        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    private func record(
        device: BluetoothDevice,
        level: BluetoothBatteryLevel,
        save shouldSave: Bool
    ) -> Bool {
        let now = Date()
        var changed = false
        let values: [(BatteryChannel, Int?)] = [
            (.main, level.main),
            (.left, level.left),
            (.right, level.right),
            (.caseLevel, level.caseLevel),
        ]
        for (channel, value) in values {
            guard let value, (0...100).contains(value) else { continue }
            if append(device: device, channel: channel, level: value, now: now) {
                changed = true
            }
        }
        if changed, shouldSave { save() }
        return changed
    }

    private func append(
        device: BluetoothDevice,
        channel: BatteryChannel,
        level: Int,
        now: Date
    ) -> Bool {
        let key = SampleKey(deviceKey: Self.usageKey(for: device), channel: channel)
        if let last = lastSample[key] {
            if last.level == level, now.timeIntervalSince(last.timestamp) < Self.heartbeat {
                return false
            }
        }
        let sample = BatterySample(
            id: UUID(),
            deviceKey: key.deviceKey,
            deviceName: device.name,
            deviceSymbol: device.symbolName,
            channel: channel,
            level: level,
            timestamp: now
        )
        samples.append(sample)
        lastSample[key] = (level: level, timestamp: now)
        if samples.count > Self.maxSamples {
            samples.removeFirst(samples.count - Self.maxSamples)
        }
        return true
    }

    func shutdown() {
        saveNow()
    }

    // MARK: - 查询

    var hasData: Bool { !samples.isEmpty }

    func deviceOptions() -> [BatteryDeviceOption] {
        var accumulators: [String: DeviceAccumulator] = [:]
        for sample in samples {
            var accumulator = accumulators[sample.deviceKey] ?? DeviceAccumulator(
                name: sample.deviceName,
                symbol: sample.deviceSymbol,
                latest: .distantPast,
                channels: []
            )
            accumulator.channels.insert(sample.channel)
            if sample.timestamp >= accumulator.latest {
                accumulator.name = sample.deviceName
                accumulator.symbol = sample.deviceSymbol
                accumulator.latest = sample.timestamp
            }
            accumulators[sample.deviceKey] = accumulator
        }
        return accumulators.map { key, accumulator in
            BatteryDeviceOption(
                deviceKey: key,
                name: accumulator.name,
                symbolName: accumulator.symbol,
                channels: BatteryChannel.allCases.filter { accumulator.channels.contains($0) }
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func samples(
        for deviceKey: String,
        channel: BatteryChannel? = nil,
        since: Date? = nil
    ) -> [BatterySample] {
        samples.filter { sample in
            sample.deviceKey == deviceKey
                && (channel == nil || sample.channel == channel)
                && (since == nil || sample.timestamp >= since!)
        }
        .sorted { $0.timestamp < $1.timestamp }
    }

    /// 单小时耗电量估算：使用最近 N 天中电量下降的区间计算平均 %/小时。
    func drainEstimate(
        for deviceKey: String,
        channel: BatteryChannel,
        lookbackDays: Int = 7,
        now: Date = Date()
    ) -> BatteryDrainEstimate? {
        let since = now.addingTimeInterval(-Double(max(1, lookbackDays)) * 86_400)
        let series = samples(for: deviceKey, channel: channel, since: since)
        guard let latest = series.last else { return nil }

        var totalDrop = 0.0
        var totalHours = 0.0
        if series.count >= 2 {
            for index in 1..<series.count {
                let previous = series[index - 1]
                let current = series[index]
                let hours = current.timestamp.timeIntervalSince(previous.timestamp) / 3600
                guard hours > (5.0 / 3600), hours <= 12 else { continue }
                let drop = Double(previous.level - current.level)
                if drop > 0 {
                    totalDrop += drop
                    totalHours += hours
                }
            }
        }

        let perHour: Double? = (totalHours > 0 && totalDrop > 0)
            ? totalDrop / totalHours
            : nil
        let remaining: Double? = perHour.map {
            $0 > 0 ? Double(latest.level) / $0 : 0
        }

        return BatteryDrainEstimate(
            deviceKey: deviceKey,
            deviceName: latest.deviceName,
            deviceSymbol: latest.deviceSymbol,
            channel: channel,
            currentLevel: latest.level,
            percentPerHour: perHour,
            remainingHours: remaining,
            sampleCount: series.count
        )
    }

    /// 每副耳机使用一个代表通道做续航对比（优先整体 / 左耳）。
    func drainEstimates(lookbackDays: Int = 7, now: Date = Date()) -> [BatteryDrainEstimate] {
        let preferred: [BatteryChannel] = [.main, .left, .right, .caseLevel]
        return deviceOptions().compactMap { option in
            guard let channel = preferred.first(where: { option.channels.contains($0) }) else {
                return nil
            }
            return drainEstimate(
                for: option.deviceKey,
                channel: channel,
                lookbackDays: lookbackDays,
                now: now
            )
        }
        .sorted {
            switch ($0.percentPerHour, $1.percentPerHour) {
            case let (left?, right?): return left > right
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return $0.deviceName < $1.deviceName
            }
        }
    }

    /// 从满电附近使用到低电量的完整区间。
    func cycles(lookbackDays: Int = 365, now: Date = Date()) -> [BatteryCycle] {
        let since = now.addingTimeInterval(-Double(max(1, lookbackDays)) * 86_400)
        let preferred: [BatteryChannel] = [.main, .left, .right, .caseLevel]
        var result: [BatteryCycle] = []

        for option in deviceOptions() {
            guard let channel = preferred.first(where: { option.channels.contains($0) }) else {
                continue
            }
            let series = samples(for: option.deviceKey, channel: channel, since: since)
            guard series.count >= 2 else { continue }
            var fullSample: BatterySample?
            var previousLevel: Int?
            for sample in series {
                if sample.level >= Self.fullThreshold {
                    fullSample = sample
                    previousLevel = sample.level
                    continue
                }
                if let start = fullSample {
                    if let previousLevel, sample.level > previousLevel {
                        // 正在充电或电量回升，重置这一段。
                        fullSample = nil
                    } else if sample.level <= Self.lowThreshold {
                        result.append(
                            BatteryCycle(
                                id: UUID(),
                                deviceKey: option.deviceKey,
                                deviceName: sample.deviceName,
                                channel: channel,
                                startedAt: start.timestamp,
                                endedAt: sample.timestamp,
                                fromLevel: start.level,
                                toLevel: sample.level
                            )
                        )
                        fullSample = nil
                    }
                }
                previousLevel = sample.level
            }
        }
        return result.sorted { $0.endedAt > $1.endedAt }
    }

    /// 最近的离散电量变化点，用于“电量变化历史”。
    func recentChanges(limit: Int = 60, lookbackDays: Int = 90, now: Date = Date()) -> [BatteryChange] {
        let since = now.addingTimeInterval(-Double(max(1, lookbackDays)) * 86_400)
        var changes: [BatteryChange] = []
        for option in deviceOptions() {
            for channel in option.channels {
                let series = samples(for: option.deviceKey, channel: channel, since: since)
                guard series.count >= 2 else { continue }
                for index in 1..<series.count {
                    let previous = series[index - 1]
                    let current = series[index]
                    guard current.level != previous.level else { continue }
                    changes.append(
                        BatteryChange(
                            id: current.id,
                            date: current.timestamp,
                            deviceName: current.deviceName,
                            channel: channel,
                            fromLevel: previous.level,
                            toLevel: current.level
                        )
                    )
                }
            }
        }
        return Array(changes.sorted { $0.date > $1.date }.prefix(limit))
    }

    // MARK: - 持久化

    nonisolated static func defaultFileURL() -> URL? {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else { return nil }
        return base
            .appendingPathComponent("BudsBridge", isDirectory: true)
            .appendingPathComponent("battery-history.json")
    }

    private static func usageKey(for device: BluetoothDevice) -> String {
        let normalized = device.normalizedAddress
        return normalized.isEmpty ? "name:\(device.name)" : normalized
    }

    private static func batteryKey(for device: BluetoothDevice) -> String {
        usageKey(for: device)
    }

    private func load() {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([BatterySample].self, from: data) else {
            return
        }
        let cutoff = Date().addingTimeInterval(-Self.retention)
        samples = Array(
            decoded
                .filter { $0.timestamp >= cutoff }
                .sorted { $0.timestamp < $1.timestamp }
                .suffix(Self.maxSamples)
        )
        rebuildLastSamples()
        if Self.verbose {
            print("电量历史：加载 \(samples.count) 个采样点")
            fflush(stdout)
        }
    }

    private func rebuildLastSamples() {
        lastSample.removeAll()
        for sample in samples {
            let key = SampleKey(deviceKey: sample.deviceKey, channel: sample.channel)
            if let existing = lastSample[key], existing.timestamp > sample.timestamp {
                continue
            }
            lastSample[key] = (level: sample.level, timestamp: sample.timestamp)
        }
    }

    private func save() {
        guard persistenceEnabled, let fileURL else { return }
        let snapshot = samples
        saveQueue.async {
            Self.write(snapshot, to: fileURL)
        }
    }

    private func saveNow() {
        guard persistenceEnabled, let fileURL else { return }
        let snapshot = samples
        saveQueue.sync {
            Self.write(snapshot, to: fileURL)
        }
    }

    nonisolated private static func write(_ samples: [BatterySample], to url: URL) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(samples)
            try data.write(to: url, options: .atomic)
        } catch {
            // 电量历史写入失败不影响主功能。
        }
    }
}
