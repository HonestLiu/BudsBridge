import Foundation

/// 应用写入、小组件读取的状态快照。
///
/// 主应用与 WidgetKit 扩展是两个进程。快照同时写到两个位置：
/// - `~/Library/Application Support/BudsBridge/`：扩展未沙盒化时直接读；
/// - 扩展自己的沙盒容器：系统强制扩展沙盒时（容器路径固定且可预测，
///   未沙盒化的主应用有权写入其中）。读取时取两者中较新的一个。
struct WidgetSnapshot: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = WidgetSnapshot.currentVersion
    var updatedAt = Date.now

    /// 主设备（菜单栏跟随的那台）。
    var deviceName: String
    var deviceSymbol: String
    var isConnected: Bool

    /// 左 / 右 / 盒电量；单通道耳机只有 `main`。
    var channels: [WidgetBatteryChannel]
    var listeningMode: WidgetListeningMode?

    /// 所有已配对耳机，主设备在前。
    var devices: [WidgetDevice]
    var usage: WidgetUsage
}

extension WidgetSnapshot {
    /// 主应用每两分钟写一次心跳；超过这个时长仍标记为「已连接」的快照
    /// 说明主应用已经退出或崩溃，不再可信。
    static let liveStateMaxAge: TimeInterval = 20 * 60

    /// 应用未运行时，把「实时状态」降级为未知：保留设备名与历史统计，
    /// 但清空电量、聆听模式、连接标记与进行中的聆听时长，避免小组件
    /// 一直显示上一个耳机的状态。
    func neutralizingLiveState() -> WidgetSnapshot {
        var copy = self
        copy.isConnected = false
        copy.channels = []
        copy.listeningMode = nil
        copy.devices = devices.map { device in
            var device = device
            device.isConnected = false
            device.isPrimary = false
            device.batteryText = nil
            device.lowestLevel = nil
            return device
        }
        copy.usage.activeSeconds = 0
        return copy
    }

    /// 小组件读取时使用：已连接但长时间未刷新的快照按未连接处理。
    func expiringStaleLiveState(now: Date = .now) -> WidgetSnapshot {
        guard isConnected,
              now.timeIntervalSince(updatedAt) > Self.liveStateMaxAge else {
            return self
        }
        return neutralizingLiveState()
    }
}

/// 单个电量通道。
struct WidgetBatteryChannel: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case left
        case right
        case main
        case caseLevel
    }

    var kind: Kind
    var level: Int?
    var charging = false

    var id: Kind { kind }

    var title: String {
        switch kind {
        case .left: return "左"
        case .right: return "右"
        case .main: return "耳机"
        case .caseLevel: return "仓"
        }
    }
}

struct WidgetListeningMode: Codable, Equatable, Sendable {
    var title: String
    var symbol: String
}

/// 设备列表里的一行。
struct WidgetDevice: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var symbol: String
    var isConnected: Bool
    var isPrimary: Bool
    var batteryText: String?
    var lowestLevel: Int?
}

/// 使用统计（由应用侧计算好后写入）。
struct WidgetUsage: Codable, Equatable, Sendable {
    var todaySeconds: Double
    var weekSeconds: Double
    /// 当前正在进行的聆听会话时长；0 表示没有。
    var activeSeconds: Double
    /// 最近 7 天，从旧到新，最后一个是今天。
    var daily: [WidgetDailyUsage]
    /// 本周按设备的使用时长（降序）。可选以兼容旧快照。
    var deviceUsage: [WidgetDeviceUsage]?
}

struct WidgetDeviceUsage: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var symbol: String
    var seconds: Double
}

struct WidgetDailyUsage: Codable, Equatable, Sendable, Identifiable {
    var date: Date
    var seconds: Double
    var id: Date { date }
}

// MARK: - 存储

enum WidgetSnapshotStore {
    private static let fileName = "widget-snapshot.json"
    private static let folderName = "BudsBridge"

    /// 扩展的 bundle id 决定沙盒容器路径，改动时需与工程设置保持一致。
    private static let widgetBundleID = "com.ryumako.budsbridge.widget"

    static var sharedDirectoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(folderName, isDirectory: true)
    }

    static var sharedFileURL: URL {
        sharedDirectoryURL.appendingPathComponent(fileName)
    }

    static var containerDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers", isDirectory: true)
            .appendingPathComponent(widgetBundleID, isDirectory: true)
            .appendingPathComponent("Data/Library/Application Support", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    private static var candidateFileURLs: [URL] {
        [
            containerDirectoryURL.appendingPathComponent(fileName),
            sharedFileURL,
        ]
    }

    static func read() -> WidgetSnapshot? {
        candidateFileURLs
            .compactMap(read(from:))
            .max { $0.updatedAt < $1.updatedAt }
    }

    private static func read(from url: URL) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data),
              snapshot.version == WidgetSnapshot.currentVersion else {
            return nil
        }
        return snapshot
    }

    static func write(_ snapshot: WidgetSnapshot) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        for directory in [sharedDirectoryURL, containerDirectoryURL] {
            try? FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try? data.write(
                to: directory.appendingPathComponent(fileName),
                options: .atomic
            )
        }
    }
}

// MARK: - 格式化

enum WidgetFormat {
    static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return minutes > 0 ? "\(hours)小时\(minutes)分" : "\(hours)小时"
        }
        if minutes > 0 { return "\(minutes)分钟" }
        return total > 0 ? "不到1分钟" : "0分钟"
    }

    /// 图表纵轴用的极短格式。
    static func compactDuration(_ seconds: Double) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        if minutes >= 60 {
            let hours = Double(minutes) / 60
            return hours >= 10
                ? "\(Int(hours))h"
                : String(format: "%.1fh", hours)
        }
        return "\(minutes)m"
    }

    private static let weekdayNames = ["日", "一", "二", "三", "四", "五", "六"]

    static func weekday(_ date: Date) -> String {
        let index = Calendar.current.component(.weekday, from: date) - 1
        guard weekdayNames.indices.contains(index) else { return "" }
        return weekdayNames[index]
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func time(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }
}

// MARK: - 预览数据

extension WidgetSnapshot {
    static var preview: WidgetSnapshot {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let hours: [Double] = [1.2, 2.1, 0.4, 3.0, 1.6, 2.4, 1.1]
        let daily = hours.enumerated().map { offset, hours in
            WidgetDailyUsage(
                date: calendar.date(byAdding: .day, value: offset - 6, to: today) ?? today,
                seconds: hours * 3600
            )
        }
        return WidgetSnapshot(
            deviceName: "vivo TWS 4",
            deviceSymbol: "airpods.gen3",
            isConnected: true,
            channels: [
                WidgetBatteryChannel(kind: .left, level: 82),
                WidgetBatteryChannel(kind: .right, level: 76),
                WidgetBatteryChannel(kind: .caseLevel, level: 91, charging: true),
            ],
            listeningMode: WidgetListeningMode(title: "降噪", symbol: "ear.badge.waveform"),
            devices: [
                WidgetDevice(
                    id: "vivo", name: "vivo TWS 4", symbol: "airpods.gen3",
                    isConnected: true, isPrimary: true,
                    batteryText: "L 82% · R 76% · 仓 91%", lowestLevel: 76
                ),
                WidgetDevice(
                    id: "edifier", name: "EDIFIER W820NB", symbol: "headphones",
                    isConnected: true, isPrimary: false,
                    batteryText: "64%", lowestLevel: 64
                ),
                WidgetDevice(
                    id: "redmi", name: "Redmi Buds 5", symbol: "airpods.gen3",
                    isConnected: false, isPrimary: false,
                    batteryText: "L 45% · R 48%", lowestLevel: 45
                ),
            ],
            usage: WidgetUsage(
                todaySeconds: 1.1 * 3600 + 18 * 60,
                weekSeconds: 11.8 * 3600,
                activeSeconds: 42 * 60,
                daily: daily,
                deviceUsage: [
                    WidgetDeviceUsage(
                        id: "vivo", name: "vivo TWS 4", symbol: "airpods.gen3",
                        seconds: 6.4 * 3600
                    ),
                    WidgetDeviceUsage(
                        id: "edifier", name: "EDIFIER W820NB", symbol: "headphones",
                        seconds: 3.9 * 3600
                    ),
                    WidgetDeviceUsage(
                        id: "redmi", name: "Redmi Buds 5", symbol: "airpods.gen3",
                        seconds: 1.5 * 3600
                    ),
                ]
            )
        )
    }
}
