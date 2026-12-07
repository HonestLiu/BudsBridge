import SwiftUI

/// 使用日历页面：每日佩戴时长、使用频率、连续天数、最长记录与热力图。
struct UsageCalendarView: View {
    @ObservedObject var usage: UsageStatsModel
    @State private var monthAnchor = Calendar.current.dateInterval(of: .month, for: Date())?.start
        ?? Date()

    private let calendar = Calendar.current

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("按天统计佩戴时长；颜色越深表示当天使用越久。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                summaryGrid
                monthCard
                weeklyHeatmapCard
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var summaryGrid: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let stats = usage.calendarStats(for: .month, now: context.date)
            let frequency = Double(stats.sessionCount) / Double(max(1, stats.usedDays))
            let longestSessionDuration = stats.longestSession.map {
                max(0, ($0.endedAt ?? context.date).timeIntervalSince($0.startedAt))
            } ?? 0

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: 12)],
                spacing: 12
            ) {
                CalendarMetricTile(
                    title: "本月使用",
                    value: "\(stats.usedDays) / \(stats.totalDays) 天",
                    subtitle: "有使用记录的天数"
                )
                CalendarMetricTile(
                    title: "使用频率",
                    value: String(format: "%.1f 次/天", frequency),
                    subtitle: "共 \(stats.sessionCount) 次连接"
                )
                CalendarMetricTile(
                    title: "连续使用",
                    value: "\(stats.streakDays) 天",
                    subtitle: "截至今天的连续天数"
                )
                CalendarMetricTile(
                    title: "最长单次",
                    value: UsageFormat.duration(longestSessionDuration),
                    subtitle: stats.longestSession?.deviceName ?? "暂无记录"
                )
                CalendarMetricTile(
                    title: "最长单日",
                    value: UsageFormat.duration(stats.longestDay?.seconds ?? 0),
                    subtitle: stats.longestDay.map { UsageDateText.day.string(from: $0.date) }
                        ?? "暂无记录"
                )
            }
        }
    }

    private var monthCard: some View {
        StatsCard(title: "每月热力图", subtitle: "点击左右箭头查看其他月份", symbol: "calendar") {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let (leading, days) = usage.monthlyCalendar(
                    month: monthAnchor,
                    now: context.date
                )
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button {
                            monthAnchor = calendar.date(
                                byAdding: .month,
                                value: -1,
                                to: monthAnchor
                            ) ?? monthAnchor
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Text(UsageDateText.month.string(from: monthAnchor))
                            .font(.system(size: 12.5, weight: .semibold))

                        Spacer()

                        Button {
                            guard canGoForward(now: context.date) else { return }
                            monthAnchor = calendar.date(
                                byAdding: .month,
                                value: 1,
                                to: monthAnchor
                            ) ?? monthAnchor
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .buttonStyle(.plain)
                        .disabled(!canGoForward(now: context.date))
                    }

                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7),
                        spacing: 4
                    ) {
                        ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                            Text(symbol)
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                        }
                        ForEach(0..<leading, id: \.self) { _ in
                            Color.clear.frame(height: 34)
                        }
                        ForEach(days) { day in
                            MonthDayCell(
                                day: day,
                                isToday: calendar.isDateInToday(day.date),
                                isFuture: day.date > context.date
                            )
                        }
                    }
                }
            }
        }
    }

    private var weeklyHeatmapCard: some View {
        StatsCard(title: "最近 12 周热力图", subtitle: "每列一周，每行星期", symbol: "square.grid.3x3.fill") {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let weeks = usage.weeklyHeatmap(weeks: 12, now: context.date)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 5) {
                        VStack(spacing: 4) {
                            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                                Text(symbol)
                                    .font(.system(size: 8))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 18, height: 16)
                            }
                        }
                        ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                            VStack(spacing: 4) {
                                ForEach(0..<7, id: \.self) { index in
                                    if let day = week[index] {
                                        HeatCell(day: day)
                                    } else {
                                        Color.clear.frame(width: 16, height: 16)
                                    }
                                }
                            }
                        }
                    }

                    HStack(spacing: 4) {
                        Text("少")
                        ForEach(0..<5, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(usageHeatColor(seconds: legendSeconds(index)))
                                .frame(width: 11, height: 11)
                        }
                        Text("多")
                    }
                    .font(.system(size: 8.5))
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        return (0..<7).map { index in
            symbols[(calendar.firstWeekday - 1 + index) % 7]
        }
    }

    private func canGoForward(now: Date) -> Bool {
        guard let currentMonth = calendar.dateInterval(of: .month, for: now)?.start else {
            return false
        }
        return monthAnchor < currentMonth
    }

    private func legendSeconds(_ index: Int) -> TimeInterval {
        switch index {
        case 0: return 0
        case 1: return 15 * 60
        case 2: return 60 * 60
        case 3: return 2 * 3600
        default: return 4 * 3600
        }
    }
}

// MARK: - 子视图

private struct CalendarMetricTile: View {
    let title: String
    let value: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 16)
    }
}

private struct MonthDayCell: View {
    let day: CalendarDayUsage
    let isToday: Bool
    let isFuture: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isFuture ? Color.secondary.opacity(0.03) : usageHeatColor(seconds: day.seconds))
            Text("\(Calendar.current.component(.day, from: day.date))")
                .font(.system(size: 9.5, weight: isToday ? .bold : .regular))
                .foregroundStyle(isFuture ? Color.secondary.opacity(0.4) : Color.primary)
                .padding(4)
            if isToday {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.accentColor, lineWidth: 1.5)
            }
        }
        .frame(height: 34)
        .help("\(UsageDateText.day.string(from: day.date))：\(UsageFormat.duration(day.seconds))")
    }
}

private struct HeatCell: View {
    let day: CalendarDayUsage

    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(usageHeatColor(seconds: day.seconds))
            .frame(width: 16, height: 16)
            .help("\(UsageDateText.day.string(from: day.date))：\(UsageFormat.duration(day.seconds))")
    }
}

private func usageHeatColor(seconds: TimeInterval) -> Color {
    if seconds <= 0 { return Color.secondary.opacity(0.06) }
    if seconds < 15 * 60 { return Color.accentColor.opacity(0.16) }
    if seconds < 60 * 60 { return Color.accentColor.opacity(0.30) }
    if seconds < 2 * 3600 { return Color.accentColor.opacity(0.45) }
    if seconds < 4 * 3600 { return Color.accentColor.opacity(0.65) }
    return Color.accentColor.opacity(0.85)
}

enum UsageDateText {
    static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    static let month: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy年M月"
        return formatter
    }()
}
