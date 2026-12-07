import AppKit
import SwiftUI

/// 设备详情页：概览、电量、聆听模式、音效、使用情况与设备信息。
struct DeviceDetailPage: View {
    @EnvironmentObject var model: AppModel
    let device: BluetoothDevice

    @State private var showMoreInfo = false
    @State private var copiedMac = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard
                batteryCard
                listeningCard
                if device.isVivoAudio {
                    multiConnectCard
                }
                if hasEQ {
                    eqCard
                }
                usageCard
                deviceInfoCard
            }
            .padding(28)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 头部

    private var headerCard: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(systemName: device.symbolName)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(device.isConnected ? Color.accentColor : Color.secondary)
                .frame(width: 64, height: 64)
                .liquidGlass(
                    RoundedRectangle(cornerRadius: 18, style: .continuous),
                    tint: (device.isConnected ? Color.accentColor : Color.secondary)
                        .opacity(0.16)
                )

            VStack(alignment: .leading, spacing: 7) {
                Text(device.name)
                    .font(.system(size: 22, weight: .semibold))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    StatusDot(
                        color: statusColor,
                        size: 7,
                        pulsing: device.isConnected
                    )
                    Text(statusLabel)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(device.id)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                GlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        if let duration = activeDuration {
                            GlassBadge(
                                text: "本次连接 \(UsageFormat.duration(duration))",
                                symbol: "clock"
                            )
                        }
                        if let summary = model.bluetooth.batteryLevel(for: device)?.summary {
                            GlassBadge(
                                text: summary,
                                symbol: "battery.75percent",
                                tint: .green
                            )
                        }
                    }
                }
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                Button {
                    model.bluetooth.toggleConnection(device)
                } label: {
                    if let action = model.bluetooth.actionState(for: device),
                       action == .connecting || action == .disconnecting {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(device.isConnected ? "断开连接" : "连接")
                    }
                }
                .liquidButtonStyle(prominent: !device.isConnected)
                .disabled(model.bluetooth.actionState(for: device) != nil)

                Menu {
                    Button("刷新设备") { model.bluetooth.refresh() }
                    Button("复制 MAC 地址") { copyMac() }
                    Button("打开蓝牙设置") { openBluetoothSettings() }
                    if device.isConnected {
                        Divider()
                        Button("断开连接", role: .destructive) {
                            model.bluetooth.toggleConnection(device)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .padding(20)
        .glassCard(cornerRadius: 24)
    }

    private var statusLabel: String {
        if let action = model.bluetooth.actionState(for: device) {
            switch action {
            case .connecting: return "正在连接…"
            case .disconnecting: return "正在断开…"
            case .failed: return "连接失败"
            }
        }
        return device.isConnected ? "已连接" : "未连接"
    }

    private var statusColor: Color {
        if let action = model.bluetooth.actionState(for: device) {
            switch action {
            case .connecting, .disconnecting: return .accentColor
            case .failed: return .red
            }
        }
        return device.isConnected ? .green : .secondary
    }

    private var activeDuration: TimeInterval? {
        guard device.isConnected else { return nil }
        return model.bluetooth.usage.activeUsage(
            forDeviceKey: device.normalizedAddress
        )?.seconds
    }

    // MARK: - 电量

    private var batteryCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            GlassSectionHeader("电量", subtitle: batterySubtitle, symbol: "battery.75percent", tint: .green) {
                if device.isConnected {
                    GlassBadge(text: "实时", symbol: "dot.radiowaves.left.and.right", tint: .green)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                ForEach(batteryMetrics) { metric in
                    BatteryGaugeView(metric: metric)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(20)
        .glassCard()
    }

    private var batterySubtitle: String? {
        if device.isVivoAudio, model.state.isReady, !model.batteryCache.isEmpty {
            return "来自设备的实时读数"
        }
        return device.isConnected ? "系统蓝牙读数" : nil
    }

    private var batteryMetrics: [BatteryMetric] {
        if device.isVivoAudio, model.state.isReady, !model.batteryCache.isEmpty {
            var metrics: [BatteryMetric] = []
            if let left = model.batteryCache.left {
                metrics.append(.init(
                    title: "左",
                    level: left.level,
                    charging: left.charging,
                    stale: left.isStale
                ))
            }
            if let right = model.batteryCache.right {
                metrics.append(.init(
                    title: "右",
                    level: right.level,
                    charging: right.charging,
                    stale: right.isStale
                ))
            }
            if let charging = model.batteryCache.charging {
                metrics.append(.init(
                    title: "仓",
                    level: charging.level,
                    charging: charging.charging,
                    stale: charging.isStale
                ))
            }
            if !metrics.isEmpty { return metrics }
        }

        guard let level = model.bluetooth.batteryLevel(for: device) else {
            return [.init(title: "电量", level: nil, charging: false, stale: false)]
        }

        var metrics: [BatteryMetric] = []
        if let left = level.left {
            metrics.append(.init(title: "左", level: left, charging: false, stale: false))
        }
        if let right = level.right {
            metrics.append(.init(title: "右", level: right, charging: false, stale: false))
        }
        if let caseLevel = level.caseLevel {
            metrics.append(.init(title: "仓", level: caseLevel, charging: false, stale: false))
        }
        if metrics.isEmpty, let main = level.main {
            metrics.append(.init(title: "电量", level: main, charging: false, stale: false))
        }
        if metrics.isEmpty {
            metrics.append(.init(title: "电量", level: nil, charging: false, stale: false))
        }
        return metrics
    }

    // MARK: - 聆听模式

    private var listeningCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassSectionHeader("聆听模式", subtitle: listeningSubtitle, symbol: "ear.badge.waveform") {
                HStack(spacing: 8) {
                    if let until = cooldownUntil, until > Date() {
                        CooldownBadge(until: until)
                    }
                    if presentation?.isChanging == true {
                        ProgressView().controlSize(.small)
                    }
                }
            }

            if let presentation, presentation.availableModes.count >= 2 {
                GlassSegmentedControl(
                    options: listeningModes,
                    title: { $0.displayName },
                    icon: { $0.symbolName },
                    selection: Binding<BluetoothListeningMode?>(
                        get: { presentation.selectedMode },
                        set: { newValue in
                            guard let newValue else { return }
                            model.setListeningMode(newValue, for: device)
                        }
                    )
                )
                .disabled(presentation.isChanging || isCoolingDown)
                .opacity(presentation.isChanging || isCoolingDown ? 0.6 : 1)
            } else {
                Text("此设备不支持软件切换聆听模式。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .glassCard()
    }

    private var listeningSubtitle: String? {
        guard let presentation, presentation.availableModes.count >= 2 else { return nil }
        return "在降噪、通透与自适应之间切换"
    }

    private var presentation: BluetoothListeningModePresentation? {
        model.listeningModePresentation(for: device)
    }

    private var listeningModes: [BluetoothListeningMode] {
        guard let presentation else { return [] }
        var modes = presentation.availableModes
        if !modes.contains(.off) { modes.append(.off) }
        let order: [BluetoothListeningMode] = [.noiseCancellation, .transparency, .adaptive, .off]
        return order.filter { modes.contains($0) }
    }

    private var cooldownUntil: Date? {
        model.bluetooth.listeningModes.cooldownDeadline(for: device)
    }

    private var isCoolingDown: Bool {
        (cooldownUntil ?? .distantPast) > Date()
    }

    // MARK: - 多连接设备

    private var multiConnectCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassSectionHeader("多连接设备", subtitle: "管理同时连接这副 vivo 耳机的设备", symbol: "laptopcomputer.and.iphone") {
                if !model.canControlDevices, device.isConnected {
                    ProgressView().controlSize(.small)
                }
            }

            if model.devices.isEmpty {
                Text(model.state.isReady
                     ? "暂未读取到多连接设备。"
                     : "连接耳机后会自动读取多连接设备。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.devices) { item in
                        MultiConnectDeviceRow(
                            device: item,
                            isSelf: model.isSelf(item),
                            enabled: model.canControlDevices
                        ) {
                            model.toggleDevice(item)
                        }
                        if item.id != model.devices.last?.id {
                            Divider().opacity(0.45)
                        }
                    }
                }
            }
        }
        .padding(20)
        .glassCard()
    }

    // MARK: - 音效

    private var hasEQ: Bool { !model.eqOptions(for: device).isEmpty }

    private var eqCard: some View {
        let options = model.eqOptions(for: device)
        let pending = model.eqPending(for: device)
        return VStack(alignment: .leading, spacing: 14) {
            GlassSectionHeader("音效", subtitle: "设备端 EQ / 情景模式", symbol: "slider.horizontal.3") {
                if pending != nil {
                    ProgressView().controlSize(.small)
                }
            }

            GlassChoiceButtons(
                options: options,
                title: { $0.name },
                selection: Binding<EqOption?>(
                    get: {
                        guard let id = model.eqSelection(for: device) else { return nil }
                        return options.first { $0.id == id }
                    },
                    set: { option in
                        guard let option else { return }
                        model.setEqOption(option.id, for: device)
                    }
                )
            )
            .disabled(pending != nil)
            .opacity(pending != nil ? 0.7 : 1)
        }
        .padding(20)
        .glassCard()
    }

    // MARK: - 使用情况

    private var usageCard: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let usage = model.bluetooth.usage
            let key = device.normalizedAddress
            let today = usage.summary(forDeviceKey: key, period: .today, now: context.date)
            let week = usage.summary(forDeviceKey: key, period: .week, now: context.date)
            let current = usage.activeUsage(forDeviceKey: key, now: context.date)

            VStack(alignment: .leading, spacing: 16) {
                GlassSectionHeader("使用情况", subtitle: "连接后自动累计", symbol: "clock") {
                    Button("查看全部统计") {
                        model.navigate(to: .statistics)
                    }
                    .buttonStyle(.link)
                }

                HStack(spacing: 0) {
                    UsageMetricView(title: "今日", seconds: today)
                    Divider().frame(height: 34)
                    UsageMetricView(title: "本周", seconds: week)
                    Divider().frame(height: 34)
                    UsageMetricView(
                        title: "当前连接",
                        seconds: current?.seconds ?? 0,
                        emptyText: device.isConnected ? "—" : "未连接"
                    )
                }
            }
            .padding(20)
            .glassCard()
        }
    }

    // MARK: - 设备信息

    private var deviceInfoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader("设备信息", symbol: "info.circle") {
                HStack(spacing: 8) {
                    Text(device.id)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button {
                        copyMac()
                    } label: {
                        Image(systemName: copiedMac ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("复制 MAC 地址")
                }
            }

            infoRow("设备类型", deviceTypeLabel)
            infoRow("连接状态", device.isConnected ? "已连接" : "未连接")

            DisclosureGroup("更多技术信息", isExpanded: $showMoreInfo) {
                VStack(alignment: .leading, spacing: 8) {
                    infoRow("厂商", vendorLabel)
                    infoRow("控制协议", controlProtocolLabel)
                    infoRow("控制通道", controlChannelLabel)
                    infoRow("固件", "不可读取")
                }
                .padding(.top, 6)
            }
            .font(.callout)
        }
        .padding(20)
        .glassCard()
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 74, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(.callout)
    }

    private var deviceTypeLabel: String {
        if device.airPodsModel != nil { return "真无线耳机" }
        switch device.symbolName {
        case "headphones": return "头戴式耳机"
        case "hifispeaker": return "音箱"
        default: return "蓝牙音频设备"
        }
    }

    private var vendorLabel: String {
        if device.isEdifierAudio { return "漫步者 EDIFIER" }
        if device.isVivoAudio { return "vivo / iQOO" }
        if device.isRedmiAudio { return "小米 / Redmi" }
        if device.isAirPods { return "Apple" }
        if device.isHuaweiAudio { return "HUAWEI" }
        if device.isOppoAudio { return "OPPO / OnePlus / realme" }
        return "未知"
    }

    private var controlProtocolLabel: String {
        if device.isVivoAudio { return "vivo GAIA" }
        if device.isEdifierAudio { return "Edifier BLE" }
        if device.isAirPods { return "CoreAudio lstm / lsms" }
        if device.isHuaweiAudio { return "HUAWEI SPP" }
        if device.isRedmiAudio { return "FD2D / RCSP" }
        if device.isOppoAudio { return "OPO v1" }
        return "系统蓝牙"
    }

    private var controlChannelLabel: String {
        if device.isVivoAudio { return "BLE GATT" }
        if device.isEdifierAudio { return "BLE GATT" }
        if device.isAirPods { return "CoreAudio" }
        if device.isHuaweiAudio || device.isRedmiAudio || device.isOppoAudio {
            return "RFCOMM / SPP"
        }
        return "Classic Bluetooth"
    }

    // MARK: - 操作

    private func copyMac() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(device.id, forType: .string)
        copiedMac = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            copiedMac = false
        }
    }

    private func openBluetoothSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.bluetooth",
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) {
                return
            }
        }
    }
}

// MARK: - 子视图

private struct BatteryMetric: Identifiable {
    let title: String
    let level: Int?
    let charging: Bool
    let stale: Bool

    var id: String { title }
}

private struct BatteryGaugeView: View {
    let metric: BatteryMetric

    private var progress: Double {
        Double(metric.level ?? 0) / 100
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.12), lineWidth: 8)

                if metric.level == nil {
                    Circle()
                        .strokeBorder(
                            Color.secondary.opacity(0.28),
                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])
                        )
                        .frame(width: 70, height: 70)
                } else {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            AngularGradient(
                                colors: [tint.opacity(0.55), tint],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 8, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.snappy(duration: 0.6), value: progress)
                }

                VStack(spacing: 1) {
                    Image(systemName: batterySymbol)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(tint)
                    Text(metric.level.map { "\($0)%" } ?? "—")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(metric.level == nil ? Color.secondary : Color.primary)
                }
            }
            .frame(width: 78, height: 78)

            HStack(spacing: 4) {
                Text(metric.title)
                    .font(.system(size: 11.5, weight: .medium))
                if metric.charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(.green)
                }
            }
            .foregroundStyle(.secondary)

            if metric.stale {
                Text("上次读数")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .help(metric.stale ? "非当前状态" : "")
    }

    private var batterySymbol: String {
        guard let level = metric.level else { return "questionmark.circle" }
        switch level {
        case 90...: return "battery.100percent"
        case 65...: return "battery.75percent"
        case 40...: return "battery.50percent"
        case 15...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    private var tint: Color {
        if metric.stale { return .secondary }
        if metric.charging { return .green }
        guard let level = metric.level else { return .secondary }
        if level < 20 { return .red }
        return .green
    }
}

private struct UsageMetricView: View {
    let title: String
    let seconds: TimeInterval
    var emptyText: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(displayText)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
    }

    private var displayText: String {
        if seconds <= 0, let emptyText { return emptyText }
        return UsageFormat.duration(seconds)
    }
}

private struct MultiConnectDeviceRow: View {
    let device: MultiConnectDevice
    let isSelf: Bool
    let enabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(statusColor.opacity(0.14))
                    .frame(width: 34, height: 34)
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(statusColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.system(size: 12.5, weight: isSelf ? .semibold : .regular))
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 5, height: 5)
                    Text(device.stateLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text(device.macAddress)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if isSelf {
                Text("当前主机")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.10), in: Capsule())
            } else {
                Button(action: action) {
                    Text(device.isConnected ? "断开" : "连接")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(minWidth: 44)
                }
                .liquidButtonStyle()
                .controlSize(.small)
                .disabled(!enabled)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.04) : .clear)
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(isSelf ? "当前主机，不能断开" : device.macAddress)
    }

    private var symbol: String {
        if isSelf { return "laptopcomputer" }
        if device.isActive { return "wave.3.right" }
        return "headphones"
    }

    private var statusColor: Color {
        if isSelf { return .accentColor }
        if device.isActive { return .green }
        if device.isConnected { return .orange }
        return .secondary
    }
}
