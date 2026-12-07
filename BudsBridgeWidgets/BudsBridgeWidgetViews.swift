import SwiftUI
import WidgetKit

// MARK: - 调色板与背景

enum WidgetPalette {
    static let accent = Color(red: 0.30, green: 0.48, blue: 1.00)
    static let deepAccent = Color(red: 0.13, green: 0.22, blue: 0.72)
    static let good = Color(red: 0.20, green: 0.78, blue: 0.47)
    static let low = Color(red: 0.98, green: 0.36, blue: 0.33)
}

struct WidgetBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if colorScheme == .dark {
                LinearGradient(
                    colors: [
                        Color(red: 0.09, green: 0.12, blue: 0.26),
                        Color(red: 0.04, green: 0.05, blue: 0.11),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [WidgetPalette.accent.opacity(0.30), .clear],
                    center: .topTrailing,
                    startRadius: 8,
                    endRadius: 240
                )
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.95, green: 0.97, blue: 1.00),
                        Color(red: 0.87, green: 0.91, blue: 0.99),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [WidgetPalette.accent.opacity(0.16), .clear],
                    center: .topLeading,
                    startRadius: 6,
                    endRadius: 220
                )
            }
        }
    }
}

// MARK: - 基础组件

/// 圆形电量表：与应用详情页的电量环同一套语言。
struct BatteryRingView: View {
    let channel: WidgetBatteryChannel
    var size: CGFloat = 60
    var lineWidth: CGFloat = 6
    var showsTitle = true

    private var tint: Color {
        if channel.charging { return WidgetPalette.good }
        guard let level = channel.level else { return .secondary }
        return level < 20 ? WidgetPalette.low : WidgetPalette.good
    }

    private var progress: CGFloat {
        CGFloat(max(0, min(100, channel.level ?? 0))) / 100
    }

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.09), lineWidth: lineWidth)

                if let _ = channel.level {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            AngularGradient(
                                colors: [tint.opacity(0.45), tint],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .shadow(color: tint.opacity(0.35), radius: 3)
                } else {
                    Circle()
                        .strokeBorder(
                            Color.secondary.opacity(0.30),
                            style: StrokeStyle(lineWidth: 1.2, dash: [3, 3])
                        )
                        .frame(width: size * 0.58, height: size * 0.58)
                }

                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text(channel.level.map(String.init) ?? "—")
                            .font(.system(size: size * 0.30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(channel.level == nil ? Color.secondary : Color.primary)
                        if channel.level != nil {
                            Text("%")
                                .font(.system(size: size * 0.13, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if channel.charging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: size * 0.11, weight: .bold))
                            .foregroundStyle(WidgetPalette.good)
                    }
                }
            }
            .frame(width: size, height: size)

            if showsTitle {
                Text(channel.title)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 聆听模式胶囊。
struct ModePill: View {
    let mode: WidgetListeningMode?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: mode?.symbol ?? "ear")
                .font(.system(size: 9, weight: .semibold))
            Text(mode?.title ?? "—")
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(WidgetPalette.accent)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule(style: .continuous).fill(WidgetPalette.accent.opacity(0.14)))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(WidgetPalette.accent.opacity(0.20), lineWidth: 0.5)
        )
    }
}

struct ConnectionDot: View {
    let isConnected: Bool

    var body: some View {
        Circle()
            .fill(isConnected ? WidgetPalette.good : Color.secondary.opacity(0.45))
            .frame(width: 6, height: 6)
            .shadow(color: isConnected ? WidgetPalette.good.opacity(0.6) : .clear, radius: 2)
            .accessibilityLabel(isConnected ? "已连接" : "未连接")
    }
}

/// 设备图标 + 名称 + 连接状态。
struct WidgetDeviceHeader: View {
    let snapshot: WidgetSnapshot
    var iconSize: CGFloat = 24
    var titleSize: CGFloat = 12

    var body: some View {
        HStack(spacing: iconSize * 0.36) {
            ZStack {
                RoundedRectangle(cornerRadius: iconSize * 0.32, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                WidgetPalette.accent.opacity(0.30),
                                WidgetPalette.deepAccent.opacity(0.20),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: iconSize * 0.32, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                    )
                Image(systemName: snapshot.deviceSymbol)
                    .font(.system(size: iconSize * 0.50, weight: .medium))
                    .foregroundStyle(WidgetPalette.accent)
            }
            .frame(width: iconSize, height: iconSize)

            VStack(alignment: .leading, spacing: 1) {
                Text(snapshot.deviceName)
                    .font(.system(size: titleSize, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(spacing: 4) {
                    Circle()
                        .fill(snapshot.isConnected
                              ? WidgetPalette.good
                              : Color.secondary.opacity(0.45))
                        .frame(width: 4.5, height: 4.5)
                    Text(snapshot.isConnected ? "已连接" : "未连接")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 2)
        }
    }
}

/// 近 7 天聆听柱状图。
struct UsageBars: View {
    let daily: [WidgetDailyUsage]
    var barHeight: CGFloat = 54
    var spacing: CGFloat = 6
    var showsWeekday = true

    private var maxSeconds: Double {
        max(daily.map(\.seconds).max() ?? 0, 60)
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: spacing) {
            ForEach(daily) { day in
                let isToday = Calendar.current.isDateInToday(day.date)
                VStack(spacing: 5) {
                    GeometryReader { geometry in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: isToday
                                            ? [WidgetPalette.accent, WidgetPalette.deepAccent]
                                            : [
                                                WidgetPalette.accent.opacity(0.38),
                                                WidgetPalette.accent.opacity(0.24),
                                            ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(
                                    height: max(
                                        3,
                                        geometry.size.height
                                            * CGFloat(day.seconds / maxSeconds)
                                    )
                                )
                        }
                    }
                    .frame(height: barHeight)

                    if showsWeekday {
                        Text(WidgetFormat.weekday(day.date))
                            .font(.system(size: 8.5, weight: isToday ? .bold : .medium))
                            .foregroundStyle(isToday ? WidgetPalette.accent : Color.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// 卡片式容器：面板的「玻璃卡片」在小组件里的替代。
struct WidgetCard<Content: View>: View {
    var cornerRadius: CGFloat = 14
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
    }
}

private struct UpdatedLabel: View {
    let date: Date

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 8, weight: .medium))
            Text("更新于 \(WidgetFormat.time(date))")
                .font(.system(size: 9))
        }
        .foregroundStyle(.tertiary)
        .lineLimit(1)
    }
}

private struct ActiveLabel: View {
    let seconds: Double

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "waveform")
                .font(.system(size: 8, weight: .semibold))
            Text("正在聆听 · \(WidgetFormat.duration(seconds))")
                .font(.system(size: 9, weight: .medium))
        }
        .foregroundStyle(WidgetPalette.good)
        .lineLimit(1)
    }
}

private struct VerticalDivider: View {
    var body: some View {
        LinearGradient(
            colors: [.clear, Color.primary.opacity(0.20), .clear],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(width: 1)
        .padding(.vertical, 4)
    }
}

// MARK: - 小尺寸

struct SmallBudsWidgetView: View {
    let snapshot: WidgetSnapshot

    private var rings: [WidgetBatteryChannel] {
        snapshot.channels.filter { $0.kind == .left || $0.kind == .right }
    }

    private var mainChannel: WidgetBatteryChannel? {
        snapshot.channels.first { $0.kind == .main }
    }

    private var caseChannel: WidgetBatteryChannel? {
        snapshot.channels.first { $0.kind == .caseLevel }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(WidgetPalette.accent.opacity(0.16))
                    Image(systemName: snapshot.deviceSymbol)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(WidgetPalette.accent)
                }
                .frame(width: 20, height: 20)

                Text(snapshot.deviceName)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 0)
                ConnectionDot(isConnected: snapshot.isConnected)
            }

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                if !rings.isEmpty {
                    ForEach(rings) { channel in
                        BatteryRingView(channel: channel, size: 52, lineWidth: 5.5)
                    }
                } else if let mainChannel {
                    BatteryRingView(channel: mainChannel, size: 60, lineWidth: 6)
                } else {
                    VStack(spacing: 4) {
                        Text("—")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                        Text("暂无电量")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 60, height: 60)
                }
                Spacer(minLength: 0)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                ModePill(mode: snapshot.listeningMode)

                Spacer(minLength: 0)

                if let caseChannel {
                    HStack(spacing: 3) {
                        Image(systemName: caseChannel.charging
                              ? "bolt.fill"
                              : "battery.100percent")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(caseChannel.charging
                                             ? WidgetPalette.good
                                             : Color.secondary)
                        Text("仓 \(caseChannel.level.map { "\($0)%" } ?? "—")")
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
        .padding(14)
    }
}

// MARK: - 中尺寸

struct MediumBudsWidgetView: View {
    let snapshot: WidgetSnapshot

    private var ringSize: CGFloat {
        switch snapshot.channels.count {
        case 0, 1: return 56
        case 2: return 50
        default: return 44
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                WidgetDeviceHeader(snapshot: snapshot, iconSize: 22, titleSize: 12)

                HStack(spacing: 8) {
                    if snapshot.channels.isEmpty {
                        Text("暂无电量数据")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(snapshot.channels) { channel in
                            BatteryRingView(
                                channel: channel,
                                size: ringSize,
                                lineWidth: 5.5
                            )
                        }
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    ModePill(mode: snapshot.listeningMode)
                    Spacer(minLength: 0)
                    UpdatedLabel(date: snapshot.updatedAt)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VerticalDivider()

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("今日聆听")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text("本周 \(WidgetFormat.duration(snapshot.usage.weekSeconds))")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Text(WidgetFormat.duration(snapshot.usage.todaySeconds))
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                UsageBars(daily: snapshot.usage.daily, barHeight: 44, spacing: 5)

                if snapshot.usage.activeSeconds > 0 {
                    ActiveLabel(seconds: snapshot.usage.activeSeconds)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
    }
}

// MARK: - 大尺寸

struct LargeBudsWidgetView: View {
    let snapshot: WidgetSnapshot

    private var ringSize: CGFloat {
        switch snapshot.channels.count {
        case 0, 1: return 72
        case 2: return 64
        default: return 58
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center) {
                WidgetDeviceHeader(snapshot: snapshot, iconSize: 28, titleSize: 13)
                ModePill(mode: snapshot.listeningMode)
            }

            WidgetCard {
                HStack(alignment: .center, spacing: 14) {
                    if snapshot.channels.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("暂无电量数据")
                                .font(.system(size: 12, weight: .semibold))
                            Text(snapshot.isConnected ? "耳机未上报电量" : "连接耳机后显示电量")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(snapshot.channels) { channel in
                            BatteryRingView(
                                channel: channel,
                                size: ringSize,
                                lineWidth: 6.5
                            )
                        }
                        Spacer(minLength: 0)
                    }

                    VStack(alignment: .trailing, spacing: 8) {
                        metric(
                            title: "今日",
                            value: WidgetFormat.duration(snapshot.usage.todaySeconds)
                        )
                        metric(
                            title: "本周",
                            value: WidgetFormat.duration(snapshot.usage.weekSeconds)
                        )
                    }
                }
            }

            WidgetCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("近 7 天聆听")
                            .font(.system(size: 11, weight: .semibold))
                        Spacer(minLength: 4)
                        if snapshot.usage.activeSeconds > 0 {
                            ActiveLabel(seconds: snapshot.usage.activeSeconds)
                        }
                    }
                    UsageBars(daily: snapshot.usage.daily, barHeight: 84, spacing: 8)
                }
            }

            Spacer(minLength: 0)

            HStack {
                if snapshot.usage.activeSeconds <= 0 {
                    Text(snapshot.isConnected ? "耳机在线" : "耳机未连接")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.tertiary)
                } else {
                    ActiveLabel(seconds: snapshot.usage.activeSeconds)
                }
                Spacer()
                UpdatedLabel(date: snapshot.updatedAt)
            }
        }
        .padding(16)
    }

    private func metric(title: String, value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .allowsTightening(true)
        }
    }
}

// MARK: - 超大尺寸

struct ExtraLargeBudsWidgetView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 14) {
                WidgetDeviceHeader(snapshot: snapshot, iconSize: 34, titleSize: 15)

                HStack(spacing: 14) {
                    if snapshot.channels.isEmpty {
                        Text("暂无电量数据")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(snapshot.channels) { channel in
                            BatteryRingView(channel: channel, size: 72, lineWidth: 7)
                        }
                    }
                    Spacer(minLength: 0)
                }

                ModePill(mode: snapshot.listeningMode)

                Spacer(minLength: 0)

                VStack(alignment: .leading, spacing: 5) {
                    if snapshot.usage.activeSeconds > 0 {
                        ActiveLabel(seconds: snapshot.usage.activeSeconds)
                    }
                    UpdatedLabel(date: snapshot.updatedAt)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VerticalDivider()

            VStack(alignment: .leading, spacing: 10) {
                Text("今日聆听")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(WidgetFormat.duration(snapshot.usage.todaySeconds))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                UsageBars(daily: snapshot.usage.daily, barHeight: 84, spacing: 8)

                HStack {
                    Text("本周")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(WidgetFormat.duration(snapshot.usage.weekSeconds))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VerticalDivider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("设备")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(snapshot.devices.filter(\.isConnected).count) 台在线")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }

                if snapshot.devices.isEmpty {
                    Text("没有已配对的耳机")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(snapshot.devices.prefix(4)) { device in
                        WidgetDeviceRow(device: device)
                    }
                }

                Spacer(minLength: 0)

                let deviceUsage = Array((snapshot.usage.deviceUsage ?? []).prefix(4))
                if !deviceUsage.isEmpty {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 1)
                        .padding(.vertical, 2)

                    Text("本周设备用量")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    ForEach(deviceUsage) { usage in
                        WidgetUsageRow(usage: usage)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
    }
}

private struct WidgetDeviceRow: View {
    let device: WidgetDevice

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: device.symbol)
                .font(.system(size: 10.5, weight: .medium))
                .frame(width: 16)
                .foregroundStyle(device.isConnected ? WidgetPalette.accent : Color.secondary)

            Text(device.name)
                .font(.system(size: 10.5, weight: device.isPrimary ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 4)

            if let batteryText = device.batteryText {
                Text(batteryText)
                    .font(.system(size: 8.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Circle()
                .fill(device.isConnected
                      ? WidgetPalette.good
                      : Color.secondary.opacity(0.35))
                .frame(width: 5, height: 5)
        }
        .padding(.vertical, 2)
    }
}

private struct WidgetUsageRow: View {
    let usage: WidgetDeviceUsage

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: usage.symbol)
                .font(.system(size: 10.5, weight: .medium))
                .frame(width: 16)
                .foregroundStyle(.secondary)

            Text(usage.name)
                .font(.system(size: 10.5))
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 4)

            Text(WidgetFormat.duration(usage.seconds))
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.vertical, 1.5)
    }
}

// MARK: - 空状态

struct EmptyBudsWidgetView: View {
    var body: some View {
        VStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(WidgetPalette.accent.opacity(0.14))
                    .frame(width: 46, height: 46)
                Image(systemName: "airpods.gen3")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(WidgetPalette.accent)
            }
            Text("打开 BudsBridge")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
            Text("连接耳机后显示电量与统计")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
