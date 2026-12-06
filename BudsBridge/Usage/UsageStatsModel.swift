import Combine
import Foundation

/// 一次耳机连接会话。`endedAt == nil` 表示仍在连接中。
struct UsageSession: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    /// 稳定的设备键：优先使用规范化蓝牙地址，地址为空时使用名称。
    let deviceKey: String
    var deviceName: String
    var deviceSymbol: String
    let startedAt: Date
    var endedAt: Date?
    /// 最后一次确认仍连接的时间，用于连接断开时的保守结束时间与崩溃恢复。
    var lastSeenAt: Date

    var isActive: Bool { endedAt == nil }
}

enum UsagePeriod: String, CaseIterable, Identifiable, Hashable, Sendable {
    case today
    case week
    case month
    case year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "今日"
        case .week: return "本周"
        case .month: return "本月"
        case .year: return "年度"
        }
    }
}

struct DeviceUsage: Identifiable, Equatable, Sendable {
    let deviceKey: String
    let name: String
    let symbolName: String
    let seconds: TimeInterval
    var id: String { deviceKey }
}

struct DailyUsage: Identifiable, Equatable, Sendable {
    let date: Date
    let seconds: TimeInterval
    var id: Date { date }
}

struct ActiveUsage: Identifiable, Equatable, Sendable {
    let sessionID: UUID
    let deviceKey: String
    let name: String
    let symbolName: String
    let startedAt: Date
    let seconds: TimeInterval
    var id: UUID { sessionID }
}

struct UsageSummary: Equatable, Sendable {
    let totalSeconds: TimeInterval
    let devices: [DeviceUsage]
}

struct ConnectionRecord: Identifiable, Equatable, Sendable {
    let id: UUID
    let deviceKey: String
    let deviceName: String
    let deviceSymbol: String
    let startedAt: Date
    let endedAt: Date?
    let duration: TimeInterval
}

struct ConnectionFailure: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let deviceKey: String
    let deviceName: String
    let timestamp: Date
}

struct CalendarDayUsage: Identifiable, Equatable, Sendable {
    let date: Date
    let seconds: TimeInterval
    var id: Date { date }
}

struct UsageCalendarStats: Equatable, Sendable {
    let usedDays: Int
    let totalDays: Int
    let sessionCount: Int
    let streakDays: Int
    let longestSession: UsageSession?
    let longestDay: CalendarDayUsage?
}

struct ConnectionEvent: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case connected
        case disconnected
        case failed
    }

    let id: String
    let date: Date
    let deviceKey: String
    let deviceName: String
    let deviceSymbol: String
    let kind: Kind
    let duration: TimeInterval?
}

struct ConnectionStats: Equatable, Sendable {
    let connections: Int
    let disconnects: Int
    let failures: Int
    let switches: Int
}

struct DeviceSwitch: Identifiable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let fromName: String
    let toName: String
}

/// 耳机使用时长统计。
///
/// “使用时长”定义为耳机与 Mac 保持连接的时长：随机刷新检测到连接即开始一段
/// 会话，检测到断开或应用退出时结束。数据只保存在本机 Application Support。
@MainActor
final class UsageStatsModel: ObservableObject {
    @Published private(set) var sessions: [UsageSession] = []
    @Published private(set) var failures: [ConnectionFailure] = []

    private struct DeviceAccumulator {
        var name: String
        var symbolName: String
        var latestStart: Date
        var intervals: [(start: Date, end: Date)]
    }

    private var activeByKey: [String: UUID] = [:]
    private let calendar: Calendar
    private let fileURL: URL?
    private let failuresURL: URL?
    private let saveQueue = DispatchQueue(label: "BudsBridge.UsageStats", qos: .utility)
    private static let verbose = ProcessInfo.processInfo.environment["BUDSBRIDGE_VERBOSE"] == "1"
    private(set) var trackingEnabled = true
    var persistenceEnabled = true

    init(
        calendar: Calendar = .current,
        fileURL: URL? = UsageStatsModel.defaultFileURL(),
        failuresURL: URL? = UsageStatsModel.defaultFailuresURL()
    ) {
        self.calendar = calendar
        self.fileURL = fileURL
        self.failuresURL = failuresURL
        load()
        loadFailures()
        closeOrphanedSessions()
    }

    // MARK: - 会话维护

    /// 根据最新设备列表开始 / 更新 / 结束会话。只在设备读取成功时调用，
    /// 读取失败时保持现有会话，避免把一次读失败误判成断开。
    func reconcile(devices: [BluetoothDevice]) {
        guard trackingEnabled else { return }
        let connected = devices.filter(\.isConnected)
        let now = Date()
        var changed = false
        var seenKeys: Set<String> = []

        for device in connected where !device.name.isEmpty {
            let key = Self.usageKey(for: device)
            seenKeys.insert(key)

            if let sessionID = activeByKey[key],
               let index = sessions.firstIndex(where: { $0.id == sessionID }) {
                if sessions[index].endedAt != nil {
                    activeByKey.removeValue(forKey: key)
                } else {
                    if sessions[index].deviceName != device.name {
                        sessions[index].deviceName = device.name
                        changed = true
                    }
                    if sessions[index].deviceSymbol != device.symbolName {
                        sessions[index].deviceSymbol = device.symbolName
                        changed = true
                    }
                    sessions[index].lastSeenAt = now
                    changed = true
                    continue
                }
            }

            let session = UsageSession(
                id: UUID(),
                deviceKey: key,
                deviceName: device.name,
                deviceSymbol: device.symbolName,
                startedAt: now,
                endedAt: nil,
                lastSeenAt: now
            )
            sessions.append(session)
            activeByKey[key] = session.id
            changed = true
            if Self.verbose {
                print("使用统计：开始会话 \(device.name)")
                fflush(stdout)
            }
        }

        for key in activeByKey.keys where !seenKeys.contains(key) {
            guard let sessionID = activeByKey[key],
                  let index = sessions.firstIndex(where: { $0.id == sessionID }) else { continue }
            let end = max(sessions[index].lastSeenAt, sessions[index].startedAt)
            sessions[index].endedAt = end
            sessions[index].lastSeenAt = end
            activeByKey.removeValue(forKey: key)
            changed = true
            if Self.verbose {
                print("使用统计：结束会话 \(sessions[index].deviceName) "
                      + "\(UsageFormat.duration(end.timeIntervalSince(sessions[index].startedAt)))")
                fflush(stdout)
            }
        }

        if changed {
            sessions = sessions
            save()
        }
    }

    /// 应用退出：把所有进行中的会话在退出时刻结束并立即落盘。
    func shutdown() {
        let now = Date()
        var changed = false
        for key in activeByKey.keys {
            guard let sessionID = activeByKey[key],
                  let index = sessions.firstIndex(where: { $0.id == sessionID }) else { continue }
            let end = max(now, sessions[index].startedAt)
            sessions[index].endedAt = end
            sessions[index].lastSeenAt = end
            changed = true
        }
        activeByKey.removeAll()
        if changed { sessions = sessions }
        saveNow()
        saveFailuresNow()
    }

    /// 记录一次用户发起但失败的连接尝试。
    func recordConnectionFailure(device: BluetoothDevice) {
        let failure = ConnectionFailure(
            id: UUID(),
            deviceKey: Self.usageKey(for: device),
            deviceName: device.name,
            timestamp: Date()
        )
        failures.insert(failure, at: 0)
        if failures.count > 1000 {
            failures.removeLast(failures.count - 1000)
        }
        saveFailures()
        if Self.verbose {
            print("使用统计：连接失败 \(device.name)")
            fflush(stdout)
        }
    }

    private static func usageKey(for device: BluetoothDevice) -> String {
        let normalized = device.normalizedAddress
        return normalized.isEmpty ? "name:\(device.name)" : normalized
    }

    // MARK: - 统计

    func summary(for period: UsagePeriod, now: Date = Date()) -> UsageSummary {
        let range = periodRange(period, now: now)
        var allIntervals: [(start: Date, end: Date)] = []
        var accumulators: [String: DeviceAccumulator] = [:]

        for session in sessions {
            guard let interval = clippedInterval(for: session, in: range, now: now) else { continue }
            allIntervals.append(interval)

            var accumulator = accumulators[session.deviceKey] ?? DeviceAccumulator(
                name: session.deviceName,
                symbolName: session.deviceSymbol,
                latestStart: session.startedAt,
                intervals: []
            )
            if session.startedAt >= accumulator.latestStart {
                accumulator.name = session.deviceName
                accumulator.symbolName = session.deviceSymbol
                accumulator.latestStart = session.startedAt
            }
            accumulator.intervals.append(interval)
            accumulators[session.deviceKey] = accumulator
        }

        let devices = accumulators.map { key, accumulator in
            DeviceUsage(
                deviceKey: key,
                name: accumulator.name,
                symbolName: accumulator.symbolName,
                seconds: mergedDuration(accumulator.intervals)
            )
        }
        .filter { $0.seconds >= 1 }
        .sorted { $0.seconds > $1.seconds }

        return UsageSummary(totalSeconds: mergedDuration(allIntervals), devices: devices)
    }

    /// 最近 `days` 个自然日的每日使用时长（跨设备去重）。
    func dailyTrend(days: Int = 7, now: Date = Date()) -> [DailyUsage] {
        let count = max(1, days)
        let todayStart = calendar.startOfDay(for: now)
        return (0..<count).reversed().compactMap { offset in
            guard let dayStart = calendar.date(byAdding: .day, value: -offset, to: todayStart) else {
                return nil
            }
            let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? now
            let dayEnd = min(nextDay, now)
            guard dayEnd > dayStart else {
                return DailyUsage(date: dayStart, seconds: 0)
            }
            let range = DateInterval(start: dayStart, end: dayEnd)
            let intervals = sessions.compactMap { clippedInterval(for: $0, in: range, now: now) }
            return DailyUsage(date: dayStart, seconds: mergedDuration(intervals))
        }
    }

    /// 当前仍在连接的耳机及其本次连接时长。
    func activeUsages(now: Date = Date()) -> [ActiveUsage] {
        sessions
            .filter { $0.endedAt == nil }
            .map { session in
                ActiveUsage(
                    sessionID: session.id,
                    deviceKey: session.deviceKey,
                    name: session.deviceName,
                    symbolName: session.deviceSymbol,
                    startedAt: session.startedAt,
                    seconds: max(0, now.timeIntervalSince(session.startedAt))
                )
            }
            .sorted { $0.seconds > $1.seconds }
    }

    var hasData: Bool { !sessions.isEmpty }

    /// 开启 / 关闭自动记录。关闭时结束当前所有会话。
    func setTrackingEnabled(_ enabled: Bool) {
        guard trackingEnabled != enabled else { return }
        trackingEnabled = enabled
        guard !enabled else { return }
        let now = Date()
        for key in activeByKey.keys {
            guard let sessionID = activeByKey[key],
                  let index = sessions.firstIndex(where: { $0.id == sessionID }) else { continue }
            let end = max(now, sessions[index].startedAt)
            sessions[index].endedAt = end
            sessions[index].lastSeenAt = end
        }
        activeByKey.removeAll()
        sessions = sessions
        saveNow()
    }

    /// 清除全部使用时长与连接失败记录，并删除对应文件。
    func clearAll() {
        saveQueue.sync {}
        sessions.removeAll()
        failures.removeAll()
        activeByKey.removeAll()
        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        if let failuresURL {
            try? FileManager.default.removeItem(at: failuresURL)
        }
    }

    func summary(forDeviceKey key: String, period: UsagePeriod, now: Date = Date()) -> TimeInterval {
        let range = periodRange(period, now: now)
        let intervals = sessions
            .filter { $0.deviceKey == key }
            .compactMap { clippedInterval(for: $0, in: range, now: now) }
        return mergedDuration(intervals)
    }

    func totalDuration(forDeviceKey key: String, now: Date = Date()) -> TimeInterval {
        let deviceSessions = sessions.filter { $0.deviceKey == key }
        guard let start = deviceSessions.map(\.startedAt).min() else { return 0 }
        let range = DateInterval(start: start, end: now)
        return mergedDuration(
            deviceSessions.compactMap { clippedInterval(for: $0, in: range, now: now) }
        )
    }

    func activeUsage(forDeviceKey key: String, now: Date = Date()) -> ActiveUsage? {
        activeUsages(now: now).first { $0.deviceKey == key }
    }

    func allTimeTotal(now: Date = Date()) -> TimeInterval {
        guard let start = sessions.map(\.startedAt).min() else { return 0 }
        let range = DateInterval(start: start, end: now)
        return mergedDuration(
            sessions.compactMap { clippedInterval(for: $0, in: range, now: now) }
        )
    }

    func recentConnectionRecords(limit: Int = 20, now: Date = Date()) -> [ConnectionRecord] {
        sessions
            .sorted { $0.startedAt > $1.startedAt }
            .prefix(limit)
            .map { session in
                ConnectionRecord(
                    id: session.id,
                    deviceKey: session.deviceKey,
                    deviceName: session.deviceName,
                    deviceSymbol: session.deviceSymbol,
                    startedAt: session.startedAt,
                    endedAt: session.endedAt,
                    duration: max(0, (session.endedAt ?? now).timeIntervalSince(session.startedAt))
                )
            }
    }

    // MARK: - 使用日历

    func calendarStats(for period: UsagePeriod = .month, now: Date = Date()) -> UsageCalendarStats {
        let range = periodRange(period, now: now)
        let days = dailyUsages(in: range, now: now)
        let usedDays = days.filter { $0.seconds >= 60 }.count
        let sessionsInPeriod = sessions.filter {
            $0.startedAt >= range.start && $0.startedAt <= range.end
        }
        let longestSession = sessionsInPeriod.max {
            sessionDuration($0, now: now) < sessionDuration($1, now: now)
        }
        let longestDay = days.max { $0.seconds < $1.seconds }
        return UsageCalendarStats(
            usedDays: usedDays,
            totalDays: days.count,
            sessionCount: sessionsInPeriod.count,
            streakDays: streakDays(now: now),
            longestSession: longestSession,
            longestDay: (longestDay?.seconds ?? 0) > 0 ? longestDay : nil
        )
    }

    func streakDays(now: Date = Date()) -> Int {
        var daysWithUsage: Set<Date> = []
        for session in sessions {
            var day = calendar.startOfDay(for: session.startedAt)
            let end = calendar.startOfDay(for: session.endedAt ?? now)
            while day <= end {
                daysWithUsage.insert(day)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        guard !daysWithUsage.isEmpty else { return 0 }

        var day = calendar.startOfDay(for: now)
        if !daysWithUsage.contains(day) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else {
                return 0
            }
            day = yesterday
        }
        var streak = 0
        while daysWithUsage.contains(day) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return streak
    }

    /// 区间内逐日使用时长（跨设备去重）。区间会被今天截断。
    func dailyUsages(in range: DateInterval, now: Date = Date()) -> [CalendarDayUsage] {
        let end = min(range.end, now)
        guard end > range.start else { return [] }

        var result: [CalendarDayUsage] = []
        var day = calendar.startOfDay(for: range.start)
        while day < end {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            let dayEnd = min(next, end)
            let clippedRange = DateInterval(start: max(day, range.start), end: dayEnd)
            let intervals = sessions.compactMap {
                clippedInterval(for: $0, in: clippedRange, now: now)
            }
            result.append(CalendarDayUsage(date: day, seconds: mergedDuration(intervals)))
            day = next
        }
        return result
    }

    /// 某个月的日历数据：首日前的空格数 + 当月每天的使用时长。
    func monthlyCalendar(
        month: Date,
        now: Date = Date()
    ) -> (leading: Int, days: [CalendarDayUsage]) {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let dayCount = calendar.range(of: .day, in: .month, for: interval.start)?.count else {
            return (0, [])
        }
        let first = calendar.startOfDay(for: interval.start)
        let leading = (calendar.component(.weekday, from: first)
            - calendar.firstWeekday + 7) % 7
        let usages = dailyUsages(in: interval, now: now)
        var byDay: [Date: TimeInterval] = [:]
        for usage in usages { byDay[usage.date] = usage.seconds }

        let days: [CalendarDayUsage] = (0..<dayCount).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else {
                return nil
            }
            let start = calendar.startOfDay(for: date)
            let seconds = start > now ? 0 : (byDay[start] ?? 0)
            return CalendarDayUsage(date: start, seconds: seconds)
        }
        return (leading, days)
    }

    /// 最近 N 周的热力图数据：每周 7 天，未来日期为 nil。
    func weeklyHeatmap(weeks: Int = 12, now: Date = Date()) -> [[CalendarDayUsage?]] {
        let count = max(1, weeks)
        guard let currentWeekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start,
              let start = calendar.date(
                byAdding: .day,
                value: -(count - 1) * 7,
                to: currentWeekStart
              ) else {
            return []
        }
        let usages = dailyUsages(in: DateInterval(start: start, end: now), now: now)
        var byDay: [Date: TimeInterval] = [:]
        for usage in usages { byDay[usage.date] = usage.seconds }

        var result: [[CalendarDayUsage?]] = []
        for weekIndex in 0..<count {
            guard let weekStart = calendar.date(byAdding: .day, value: weekIndex * 7, to: start) else {
                continue
            }
            var week: [CalendarDayUsage?] = []
            for dayIndex in 0..<7 {
                guard let date = calendar.date(byAdding: .day, value: dayIndex, to: weekStart) else {
                    week.append(nil)
                    continue
                }
                let dayStart = calendar.startOfDay(for: date)
                if dayStart > now {
                    week.append(nil)
                } else {
                    week.append(CalendarDayUsage(date: dayStart, seconds: byDay[dayStart] ?? 0))
                }
            }
            result.append(week)
        }
        return result
    }

    private func sessionDuration(_ session: UsageSession, now: Date) -> TimeInterval {
        max(0, (session.endedAt ?? now).timeIntervalSince(session.startedAt))
    }

    // MARK: - 连接历史

    func connectionEvents(limit: Int = 120, now: Date = Date()) -> [ConnectionEvent] {
        var events: [ConnectionEvent] = []
        for session in sessions {
            events.append(
                ConnectionEvent(
                    id: "\(session.id.uuidString)-connect",
                    date: session.startedAt,
                    deviceKey: session.deviceKey,
                    deviceName: session.deviceName,
                    deviceSymbol: session.deviceSymbol,
                    kind: .connected,
                    duration: nil
                )
            )
            if let end = session.endedAt {
                events.append(
                    ConnectionEvent(
                        id: "\(session.id.uuidString)-disconnect",
                        date: end,
                        deviceKey: session.deviceKey,
                        deviceName: session.deviceName,
                        deviceSymbol: session.deviceSymbol,
                        kind: .disconnected,
                        duration: max(0, end.timeIntervalSince(session.startedAt))
                    )
                )
            }
        }
        for failure in failures {
            events.append(
                ConnectionEvent(
                    id: failure.id.uuidString,
                    date: failure.timestamp,
                    deviceKey: failure.deviceKey,
                    deviceName: failure.deviceName,
                    deviceSymbol: "exclamationmark.triangle.fill",
                    kind: .failed,
                    duration: nil
                )
            )
        }
        return Array(events.sorted { $0.date > $1.date }.prefix(limit))
    }

    func connectionStats() -> ConnectionStats {
        let sorted = sessions.sorted { $0.startedAt < $1.startedAt }
        var switches = 0
        var previousKey: String?
        for session in sorted {
            if let previousKey, previousKey != session.deviceKey {
                switches += 1
            }
            previousKey = session.deviceKey
        }
        return ConnectionStats(
            connections: sessions.count,
            disconnects: sessions.filter { $0.endedAt != nil }.count,
            failures: failures.count,
            switches: switches
        )
    }

    func switchRecords(limit: Int = 50) -> [DeviceSwitch] {
        let sorted = sessions.sorted { $0.startedAt < $1.startedAt }
        var records: [DeviceSwitch] = []
        var previous: UsageSession?
        for session in sorted {
            if let previous, previous.deviceKey != session.deviceKey {
                records.append(
                    DeviceSwitch(
                        id: UUID(),
                        date: session.startedAt,
                        fromName: previous.deviceName,
                        toName: session.deviceName
                    )
                )
            }
            previous = session
        }
        return Array(records.sorted { $0.date > $1.date }.prefix(limit))
    }

    // MARK: - 时间区间

    private func periodRange(_ period: UsagePeriod, now: Date) -> DateInterval {
        let start: Date
        switch period {
        case .today:
            start = calendar.startOfDay(for: now)
        case .week:
            start = calendar.dateInterval(of: .weekOfYear, for: now)?.start
                ?? calendar.startOfDay(for: now)
        case .month:
            start = calendar.dateInterval(of: .month, for: now)?.start
                ?? calendar.startOfDay(for: now)
        case .year:
            start = calendar.dateInterval(of: .year, for: now)?.start
                ?? calendar.startOfDay(for: now)
        }
        return DateInterval(start: min(start, now), end: now)
    }

    private func clippedInterval(
        for session: UsageSession,
        in range: DateInterval,
        now: Date
    ) -> (start: Date, end: Date)? {
        let start = max(session.startedAt, range.start)
        let end = min(session.endedAt ?? now, range.end)
        guard end > start else { return nil }
        return (start: start, end: end)
    }

    private func mergedDuration(_ intervals: [(start: Date, end: Date)]) -> TimeInterval {
        guard !intervals.isEmpty else { return 0 }
        let sorted = intervals.sorted { $0.start < $1.start }
        var total: TimeInterval = 0
        var currentStart = sorted[0].start
        var currentEnd = sorted[0].end
        for interval in sorted.dropFirst() {
            if interval.start <= currentEnd {
                currentEnd = max(currentEnd, interval.end)
            } else {
                total += currentEnd.timeIntervalSince(currentStart)
                currentStart = interval.start
                currentEnd = interval.end
            }
        }
        total += currentEnd.timeIntervalSince(currentStart)
        return total
    }

    // MARK: - 持久化

    nonisolated static func defaultFileURL() -> URL? {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else { return nil }
        return base
            .appendingPathComponent("BudsBridge", isDirectory: true)
            .appendingPathComponent("usage.json")
    }

    nonisolated static func defaultFailuresURL() -> URL? {
        defaultFileURL()?
            .deletingLastPathComponent()
            .appendingPathComponent("connection-failures.json")
    }

    private func load() {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([UsageSession].self, from: data) else {
            return
        }
        sessions = decoded.sorted { $0.startedAt < $1.startedAt }
        if Self.verbose {
            print("使用统计：加载 \(sessions.count) 条历史记录")
            fflush(stdout)
        }
    }

    private func loadFailures() {
        guard let failuresURL,
              let data = try? Data(contentsOf: failuresURL),
              let decoded = try? JSONDecoder().decode([ConnectionFailure].self, from: data) else {
            return
        }
        failures = Array(decoded.sorted { $0.timestamp > $1.timestamp }.prefix(1000))
        if Self.verbose {
            print("使用统计：加载 \(failures.count) 条连接失败记录")
            fflush(stdout)
        }
    }

    /// 上次异常退出时留下的未结束会话，以最后一次心跳时间结束。
    private func closeOrphanedSessions() {
        var changed = false
        for index in sessions.indices where sessions[index].endedAt == nil {
            let end = max(sessions[index].lastSeenAt, sessions[index].startedAt)
            sessions[index].endedAt = end
            sessions[index].lastSeenAt = end
            changed = true
        }
        activeByKey.removeAll()
        if changed { saveNow() }
    }

    private func save() {
        guard persistenceEnabled, let fileURL else { return }
        let snapshot = sessions
        saveQueue.async {
            Self.write(snapshot, to: fileURL)
        }
    }

    private func saveNow() {
        guard persistenceEnabled, let fileURL else { return }
        let snapshot = sessions
        saveQueue.sync {
            Self.write(snapshot, to: fileURL)
        }
    }

    private func saveFailures() {
        guard persistenceEnabled, let failuresURL else { return }
        let snapshot = failures
        saveQueue.async {
            Self.write(snapshot, to: failuresURL)
        }
    }

    private func saveFailuresNow() {
        guard persistenceEnabled, let failuresURL else { return }
        let snapshot = failures
        saveQueue.sync {
            Self.write(snapshot, to: failuresURL)
        }
    }

    nonisolated private static func write<T: Encodable>(_ value: T, to url: URL) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(value)
            try data.write(to: url, options: .atomic)
        } catch {
            // 统计写入失败不影响主功能。
        }
    }
}

// MARK: - 展示格式

enum UsageFormat {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return minutes > 0 ? "\(hours)小时\(minutes)分" : "\(hours)小时"
        }
        if minutes > 0 {
            return "\(minutes)分钟"
        }
        return "\(total)秒"
    }

    static func compact(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "\(total)s"
    }

    static func chartLabel(_ seconds: TimeInterval) -> String {
        let hours = seconds / 3600
        if hours >= 10 { return String(format: "%.0fh", hours) }
        if hours >= 1 { return String(format: "%.1fh", hours) }
        return "\(Int((seconds / 60).rounded()))m"
    }
}
