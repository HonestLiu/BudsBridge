import Charts
import SwiftUI

/// 使用时长统计页面。
struct UsageDurationView: View {
    @ObservedObject var usage: UsageStatsModel
    @State private var comparisonPeriod: UsagePeriod = .today

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                summaryGrid
                currentSessionsCard
                trendCard
                comparisonCard
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("使用时长")
                .font(.system(size: 22, weight: .bold))
            Text("统计耳机与 Mac 保持连接的时间：连接后自动开始，断开后结束。数据只保存在本机。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 今日 / 本周 / 本月 / 年度

    private var summaryGrid: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: 12)],
                spacing: 12
            ) {
                ForEach(UsagePeriod.allCases) { period in
                    UsageTile(
                        title: period.title,
                        seconds: usage.summary(for: period, now: context.date).totalSeconds
                    )
                }
            }
        }
    }

    // MARK: - 当前连接

    private var currentSessionsCard: some View {
        StatsCard(title: "当前连接", subtitle: "单次连接持续时间") {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let active = usage.activeUsages(now: context.date)
                if active.isEmpty {
                    Text("当前没有耳机连接。历史记录仍会保留在下方统计中。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 10) {
                        ForEach(active) { item in
                            HStack(spacing: 10) {
                                Image(systemName: item.symbolName)
                                    .font(.system(size: 14))
                                    .frame(width: 20)
                                    .foregroundStyle(.secondary)
                                Text(item.name)
                                    .font(.system(size: 12))
                                    .lineLimit(1)
                                Spacer()
                                Text("本次连接 \(UsageFormat.duration(item.seconds))")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 每日趋势

    private var trendCard: some View {
        StatsCard(title: "每日趋势", subtitle: "最近 7 天（跨设备去重）") {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let trend = usage.dailyTrend(days: 7, now: context.date)
                if trend.allSatisfy({ $0.seconds < 1 }) {
                    Text("最近 7 天还没有使用记录。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    Chart(trend) { point in
                        BarMark(
                            x: .value("日期", point.date, unit: .day),
                            y: .value("时长", point.seconds / 3600)
                        )
                        .foregroundStyle(Color.accentColor.gradient)
                        .cornerRadius(4)
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisGridLine()
                                .foregroundStyle(Color.secondary.opacity(0.10))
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
                    .frame(height: 180)
                }
            }
        }
    }

    // MARK: - 耳机对比

    private var comparisonCard: some View {
        StatsCard(title: "耳机对比", subtitle: "所选时段内每副耳机的使用时长") {
            GlassSegmentedControl(
                options: UsagePeriod.allCases,
                title: { $0.title },
                selection: $comparisonPeriod
            )
            .frame(maxWidth: 320)

            TimelineView(.periodic(from: .now, by: 30)) { context in
                let devices = usage.summary(for: comparisonPeriod, now: context.date).devices
                if devices.isEmpty {
                    Text(usage.hasData ? "所选时段没有使用记录。" : "还没有使用记录。耳机连接后会自动开始统计。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 12) {
                        ForEach(devices) { device in
                            UsageDeviceRow(
                                device: device,
                                maxSeconds: devices.first?.seconds ?? 1
                            )
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 子视图

struct StatsCard<Content: View>: View {
    let title: String
    let subtitle: String?
    let content: Content

    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 18)
    }
}

struct UsageTile: View {
    let title: String
    let seconds: TimeInterval

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(UsageFormat.duration(seconds))
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 16)
    }
}

private struct UsageDeviceRow: View {
    let device: DeviceUsage
    let maxSeconds: TimeInterval

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.symbolName)
                .font(.system(size: 14))
                .frame(width: 20)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(device.name)
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                    Spacer()
                    Text(UsageFormat.duration(device.seconds))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.secondary.opacity(0.12))
                        Capsule()
                            .fill(Color.accentColor.gradient)
                            .frame(
                                width: max(
                                    3,
                                    geometry.size.width * CGFloat(device.seconds / max(1, maxSeconds))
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
