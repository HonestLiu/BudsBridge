import Charts
import Foundation
import SwiftUI

enum StatsPageTab: String, CaseIterable, Identifiable, Hashable {
    case usage
    case battery
    case calendar
    case connections

    var id: String { rawValue }

    var title: String {
        switch self {
        case .usage: return "使用"
        case .battery: return "电量"
        case .calendar: return "日历"
        case .connections: return "连接"
        }
    }

    var symbolName: String {
        switch self {
        case .usage: return "chart.bar.xaxis"
        case .battery: return "battery.50percent"
        case .calendar: return "calendar"
        case .connections: return "link"
        }
    }

    static var initialFromEnvironment: StatsPageTab {
        guard let raw = ProcessInfo.processInfo.environment["BUDSBRIDGE_STATS_TAB"] else {
            return .usage
        }
        return StatsPageTab(rawValue: raw) ?? .usage
    }
}

/// 使用统计页面（主窗口一级导航）。
struct StatisticsPageView: View {
    @EnvironmentObject var model: AppModel
    @State private var tab: StatsPageTab = StatsPageTab.initialFromEnvironment
    @State private var scope: UsagePeriod = .week

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            Group {
                switch tab {
                case .usage:
                    UsageOverviewView(usage: model.bluetooth.usage, scope: $scope)
                case .battery:
                    BatteryStatsView(history: model.bluetooth.batteryHistory)
                case .calendar:
                    UsageCalendarView(usage: model.bluetooth.usage)
                case .connections:
                    ConnectionHistoryView(usage: model.bluetooth.usage)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader("使用统计", subtitle: "了解耳机的使用习惯与连接情况")

            HStack(spacing: 14) {
                if tab == .usage {
                    GlassSegmentedControl(
                        options: UsagePeriod.allCases,
                        title: { $0.title },
                        selection: $scope
                    )
                    .frame(maxWidth: 360)
                    .transition(.opacity)
                }

                Spacer()

                GlassSegmentedControl(
                    options: StatsPageTab.allCases,
                    title: { $0.title },
                    icon: { $0.symbolName },
                    selection: $tab
                )
                .frame(maxWidth: 380)
            }
            .animation(.snappy(duration: 0.25), value: tab)
        }
        .padding(24)
    }
}

// MARK: - 使用概览

private struct UsageOverviewView: View {
    @ObservedObject var usage: UsageStatsModel
    @Binding var scope: UsagePeriod
    @State private var hoveredDate: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    metrics(now: now)
                    trend(now: now)
                    comparison(now: now)
                    connectionRecords(now: now)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func metrics(now: Date) -> some View {
        HStack(spacing: 0) {
            metric("今日", usage.summary(for: .today, now: now).totalSeconds)
            Divider().frame(height: 44)
            metric("本周", usage.summary(for: .week, now: now).totalSeconds)
            Divider().frame(height: 44)
            metric("本月", usage.summary(for: .month, now: now).totalSeconds)
            Divider().frame(height: 44)
            metric("累计", usage.allTimeTotal(now: now))
        }
        .padding(18)
        .glassCard()
    }

    private func metric(_ title: String, _ seconds: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(UsageFormat.duration(seconds))
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
    }

    private func trend(now: Date) -> some View {
        let trend = usage.dailyTrend(days: 7, now: now)
        return VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader("使用趋势", symbol: "chart.bar.xaxis") {
                Text("最近 7 天")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if trend.allSatisfy({ $0.seconds < 1 }) {
                Text("最近 7 天还没有使用记录。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                HoverableUsageChart(trend: trend, hoveredDate: $hoveredDate)
                    .frame(height: 200)
            }
        }
        .padding(20)
        .glassCard()
    }

    private func comparison(now: Date) -> some View {
        let devices = usage.summary(for: scope, now: now).devices
        return VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader("设备使用情况", symbol: "headphones") {
                Text("范围：\(scope.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if devices.isEmpty {
                Text("所选时段没有设备使用记录。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                let maximum = devices.first?.seconds ?? 1
                ForEach(devices) { device in
                    DeviceComparisonRow(device: device, maximum: maximum)
                }
            }
        }
        .padding(20)
        .glassCard()
    }

    private func connectionRecords(now: Date) -> some View {
        let records = usage.recentConnectionRecords(limit: 20, now: now)
        return VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader("连接记录", symbol: "clock.arrow.circlepath") {
                Text("最近 \(records.count) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if records.isEmpty {
                Text("还没有连接记录。耳机连接后会自动记录。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(records) { record in
                        HStack(spacing: 10) {
                            Image(systemName: record.deviceSymbol)
                                .font(.system(size: 13))
                                .frame(width: 20)
                                .foregroundStyle(.secondary)
                            Text(record.deviceName)
                                .font(.callout)
                                .lineLimit(1)
                            Spacer()
                            Text(record.startedAt, format: .dateTime.month().day().hour().minute())
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(record.endedAt == nil ? "连接中" : "已断开")
                                .font(.caption)
                                .foregroundStyle(record.endedAt == nil ? Color.green : Color.secondary)
                                .frame(width: 48, alignment: .leading)
                            Text(UsageFormat.duration(record.duration))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 78, alignment: .trailing)
                        }
                        .padding(.vertical, 7)
                        if record.id != records.last?.id {
                            Divider().opacity(0.4)
                        }
                    }
                }
            }
        }
        .padding(20)
        .glassCard()
    }
}

// MARK: - 趋势图

private struct HoverableUsageChart: View {
    let trend: [DailyUsage]
    @Binding var hoveredDate: Date?

    var body: some View {
        Chart {
            ForEach(trend) { point in
                BarMark(
                    x: .value("日期", point.date, unit: .day),
                    y: .value("时长", point.seconds / 3600)
                )
                .foregroundStyle(
                    Calendar.current.isDateInToday(point.date)
                        ? Color.accentColor
                        : Color.accentColor.opacity(0.35)
                )
                .cornerRadius(4)
            }

            if let selectedPoint {
                RuleMark(x: .value("日期", selectedPoint.date))
                    .foregroundStyle(Color.secondary.opacity(0.35))
                PointMark(
                    x: .value("日期", selectedPoint.date),
                    y: .value("时长", selectedPoint.seconds / 3600)
                )
                .foregroundStyle(Color.accentColor)
                .annotation(position: .top) {
                    Text(UsageFormat.duration(selectedPoint.seconds))
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule())
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.10))
                AxisValueLabel(format: .dateTime.weekday(.narrow))
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let hours = value.as(Double.self) {
                        Text(UsageFormat.chartLabel(hours * 3600))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let plotFrame = proxy.plotFrame else { return }
                            let x = location.x - geometry[plotFrame].origin.x
                            guard let date: Date = proxy.value(atX: x) else {
                                hoveredDate = nil
                                return
                            }
                            hoveredDate = trend.min {
                                abs($0.date.timeIntervalSince(date))
                                    < abs($1.date.timeIntervalSince(date))
                            }?.date
                        case .ended:
                            hoveredDate = nil
                        }
                    }
            }
        }
    }

    private var selectedPoint: DailyUsage? {
        guard let hoveredDate else { return nil }
        return trend.first {
            Calendar.current.isDate($0.date, inSameDayAs: hoveredDate)
        }
    }
}

// MARK: - 对比行

private struct DeviceComparisonRow: View {
    let device: DeviceUsage
    let maximum: TimeInterval

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.symbolName)
                .font(.system(size: 13))
                .frame(width: 20)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(device.name)
                        .font(.callout)
                        .lineLimit(1)
                    Spacer()
                    Text(UsageFormat.duration(device.seconds))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.secondary.opacity(0.12))
                        Capsule()
                            .fill(Color.accentColor.opacity(0.75))
                            .frame(
                                width: max(
                                    3,
                                    geometry.size.width
                                        * CGFloat(device.seconds / max(1, maximum))
                                )
                            )
                    }
                }
                .frame(height: 6)
            }
        }
        .padding(.vertical, 2)
    }
}
