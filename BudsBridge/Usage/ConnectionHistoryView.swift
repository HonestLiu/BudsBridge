import SwiftUI

/// 连接历史页面：连接/断开时间、持续时间、失败记录、断连次数与设备切换。
struct ConnectionHistoryView: View {
    @ObservedObject var usage: UsageStatsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("记录耳机与 Mac 的连接、断开、失败与设备切换。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                summaryGrid
                eventsCard
                failuresCard
                switchesCard
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var summaryGrid: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let stats = usage.connectionStats()
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: 12)],
                spacing: 12
            ) {
                ConnectionMetricTile(
                    title: "连接次数",
                    value: "\(stats.connections)",
                    tint: .green
                )
                ConnectionMetricTile(
                    title: "断开次数",
                    value: "\(stats.disconnects)",
                    tint: .secondary
                )
                ConnectionMetricTile(
                    title: "连接失败",
                    value: "\(stats.failures)",
                    tint: .red
                )
                ConnectionMetricTile(
                    title: "设备切换",
                    value: "\(stats.switches)",
                    tint: .accentColor
                )
            }
        }
    }

    private var eventsCard: some View {
        StatsCard(title: "最近连接记录", subtitle: "连接、断开与连接失败", symbol: "link") {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                let events = usage.connectionEvents(limit: 80)
                if events.isEmpty {
                    Text("还没有连接记录。耳机连接后会自动记录。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(events) { event in
                            ConnectionEventRow(event: event)
                            if event.id != events.last?.id {
                                Divider().opacity(0.4)
                            }
                        }
                    }
                }
            }
        }
    }

    private var failuresCard: some View {
        StatsCard(title: "连接失败记录", subtitle: "用户发起但未成功的连接尝试", symbol: "exclamationmark.triangle") {
            if usage.failures.isEmpty {
                Text("没有连接失败记录。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(usage.failures.prefix(30)) { failure in
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                            Text(failure.deviceName)
                                .font(.system(size: 11.5))
                                .lineLimit(1)
                            Spacer()
                            Text(failure.timestamp, format: .dateTime.month().day().hour().minute())
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var switchesCard: some View {
        StatsCard(title: "设备切换记录", subtitle: "从一副耳机切换到另一副", symbol: "arrow.left.arrow.right") {
            let switches = usage.switchRecords(limit: 30)
            if switches.isEmpty {
                Text("还没有设备切换记录。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(switches) { record in
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            Text(record.fromName)
                                .font(.system(size: 11))
                                .lineLimit(1)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 8))
                                .foregroundStyle(.tertiary)
                            Text(record.toName)
                                .font(.system(size: 11))
                                .lineLimit(1)
                            Spacer()
                            Text(record.date, format: .dateTime.month().day().hour().minute())
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 子视图

private struct ConnectionMetricTile: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 16)
    }
}

private struct ConnectionEventRow: View {
    let event: ConnectionEvent

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .frame(width: 20)
                .foregroundStyle(tint)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(event.deviceName)
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                    Text(label)
                        .font(.system(size: 9.5))
                        .foregroundStyle(tint)
                }
                if let duration = event.duration {
                    Text("持续 \(UsageFormat.duration(duration))")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Text(event.date, format: .dateTime.month().day().hour().minute())
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 7)
    }

    private var icon: String {
        switch event.kind {
        case .connected: return event.deviceSymbol
        case .disconnected: return "bolt.horizontal.circle"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var label: String {
        switch event.kind {
        case .connected: return "已连接"
        case .disconnected: return "已断开"
        case .failed: return "连接失败"
        }
    }

    private var tint: Color {
        switch event.kind {
        case .connected: return .green
        case .disconnected: return .secondary
        case .failed: return .red
        }
    }
}
