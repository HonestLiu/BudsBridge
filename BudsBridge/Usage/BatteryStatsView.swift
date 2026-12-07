import Charts
import SwiftUI

/// 电量统计页面。
struct BatteryStatsView: View {
    @ObservedObject var history: BatteryHistoryModel
    @State private var selectedDeviceKey = ""
    @State private var chartRange: BatteryChartRange = .week

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("根据连接期间的电量变化估算耗电；设备断开后不会记录。数据只保存在本机。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                drainCard
                cyclesCard
                curveCard
                changesCard
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var drainCard: some View {
        StatsCard(title: "耗电估算", subtitle: "最近 7 天平均，按代表通道估算", symbol: "bolt.fill") {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let estimates = history.drainEstimates(now: context.date)
                if estimates.isEmpty {
                    Text("还没有足够的电量记录。耳机连接后会按电量变化自动采样。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 12) {
                        ForEach(estimates) { estimate in
                            BatteryDrainRow(estimate: estimate)
                        }
                    }
                }
            }
        }
    }

    private var cyclesCard: some View {
        StatsCard(title: "满电到低电量记录", subtitle: "从 ≥95% 使用到 ≤20% 的完整区间", symbol: "battery.25percent") {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let cycles = history.cycles(now: context.date)
                if cycles.isEmpty {
                    Text("还没有完整记录。电量从 95% 以上降到 20% 以下后会出现在这里。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 10) {
                        ForEach(Array(cycles.prefix(20))) { cycle in
                            BatteryCycleRow(cycle: cycle)
                        }
                    }
                }
            }
        }
    }

    private var curveCard: some View {
        StatsCard(title: "电池变化曲线", subtitle: "按设备查看电量随时间的变化", symbol: "chart.xyaxis.line") {
            let options = history.deviceOptions()
            if options.isEmpty {
                Text("还没有电量记录。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 12) {
                    Picker("设备", selection: Binding(
                            get: { resolvedDeviceKey(options) },
                            set: { selectedDeviceKey = $0 }
                        )
                    ) {
                        ForEach(options) { option in
                            Text(option.name).tag(option.deviceKey)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)

                    Spacer()

                    GlassSegmentedControl(
                        options: BatteryChartRange.allCases,
                        title: { $0.title },
                        selection: $chartRange
                    )
                    .frame(maxWidth: 260)
                }

                let series = history.samples(
                    for: resolvedDeviceKey(options),
                    since: Date().addingTimeInterval(-chartRange.seconds)
                )
                if series.isEmpty {
                    Text("所选周期内没有电量记录。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    Chart(series) { sample in
                        LineMark(
                            x: .value("时间", sample.timestamp),
                            y: .value("电量", sample.level)
                        )
                        .foregroundStyle(by: .value("通道", sample.channel.title))
                        .symbol(by: .value("通道", sample.channel.title))
                        .interpolationMethod(.monotone)
                    }
                    .chartYScale(domain: 0...100)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                            AxisGridLine()
                                .foregroundStyle(Color.secondary.opacity(0.10))
                            AxisValueLabel(format: .dateTime.month().day())
                        }
                    }
                    .chartYAxis {
                        AxisMarks(values: [0, 20, 40, 60, 80, 100]) { value in
                            AxisGridLine()
                            AxisValueLabel {
                                if let level = value.as(Int.self) {
                                    Text("\(level)%")
                                }
                            }
                        }
                    }
                    .frame(height: 230)
                }
            }
        }
    }

    private var changesCard: some View {
        StatsCard(title: "电量变化历史", subtitle: "最近 90 天的离散变化点", symbol: "clock.arrow.circlepath") {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let changes = history.recentChanges(limit: 40, now: context.date)
                if changes.isEmpty {
                    Text("还没有电量变化记录。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 7) {
                        ForEach(changes) { change in
                            HStack(spacing: 8) {
                                Image(systemName: change.toLevel > change.fromLevel
                                      ? "arrow.up.circle.fill"
                                      : "arrow.down.circle")
                                    .font(.system(size: 11))
                                    .foregroundStyle(change.toLevel > change.fromLevel
                                                     ? Color.green
                                                     : Color.secondary)
                                Text(change.deviceName)
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                Text(change.channel.title)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(change.fromLevel)% → \(change.toLevel)%")
                                    .font(.system(size: 11, design: .monospaced))
                                Text(change.date, format: .dateTime.month().day().hour().minute())
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func resolvedDeviceKey(_ options: [BatteryDeviceOption]) -> String {
        options.contains(where: { $0.deviceKey == selectedDeviceKey })
            ? selectedDeviceKey
            : (options.first?.deviceKey ?? "")
    }
}

enum BatteryChartRange: String, CaseIterable, Identifiable, Hashable {
    case day
    case week
    case month

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: return "24 小时"
        case .week: return "7 天"
        case .month: return "30 天"
        }
    }

    var seconds: TimeInterval {
        switch self {
        case .day: return 86_400
        case .week: return 7 * 86_400
        case .month: return 30 * 86_400
        }
    }
}

private struct BatteryDrainRow: View {
    let estimate: BatteryDrainEstimate

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: estimate.deviceSymbol)
                .font(.system(size: 14))
                .frame(width: 20)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(estimate.deviceName)
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                    Text("· \(estimate.channel.title)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let level = estimate.currentLevel {
                        Text("\(level)%")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                }

                HStack(spacing: 12) {
                    if let rate = estimate.percentPerHour {
                        Text(String(format: "%.2f%%/小时", rate))
                    } else {
                        Text("数据不足")
                    }
                    if let hours = estimate.remainingHours {
                        Text(formatRemainingHours(hours))
                    }
                    Spacer()
                    Text("\(estimate.sampleCount) 个采样点")
                        .foregroundStyle(.tertiary)
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.secondary.opacity(0.12))
                        Capsule()
                            .fill(levelColor)
                            .frame(
                                width: max(
                                    3,
                                    geometry.size.width * CGFloat(estimate.currentLevel ?? 0) / 100
                                )
                            )
                    }
                }
                .frame(height: 6)
            }
        }
    }

    private var levelColor: Color {
        guard let level = estimate.currentLevel else { return .secondary }
        if level < 20 { return .red }
        if level < 40 { return .orange }
        return .accentColor
    }
}

private struct BatteryCycleRow: View {
    let cycle: BatteryCycle

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "headphones")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(cycle.deviceName)
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                Text(cycle.channel.title)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(cycle.fromLevel)% → \(cycle.toLevel)%")
                    .font(.system(size: 11, design: .monospaced))
            }
            HStack(spacing: 6) {
                Text(cycle.startedAt, format: .dateTime.month().day().hour().minute())
                Text("→")
                Text(cycle.endedAt, format: .dateTime.month().day().hour().minute())
                Spacer()
                Text(UsageFormat.duration(cycle.duration))
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
        }
    }
}

private func formatRemainingHours(_ hours: Double) -> String {
    if hours >= 48 {
        return String(format: "约 %.1f 天", hours / 24)
    }
    if hours >= 1 {
        return String(format: "约 %.1f 小时", hours)
    }
    return "约 \(Int((hours * 60).rounded())) 分钟"
}
