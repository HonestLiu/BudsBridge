import SwiftUI

/// 状态栏下拉面板。
///
/// 面板以「当前主设备」为中心：顶部是设备名与电量，中间是该设备支持的降噪
/// 模式（vivo GAIA、AirPods CoreAudio、HUAWEI / Redmi / OPPO 厂商 SPP 都归一到
/// 同一组胶囊按钮），下面是所有已配对的蓝牙耳机，可直接连接 / 断开或切换主设备。
struct PanelView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let modes = model.primaryModes, modes.availableModes.count >= 2 {
                Divider().padding(.vertical, 10)
                modeSection(modes)
            }
            if model.isEdifierPrimary, model.primaryModes != nil {
                Divider().padding(.vertical, 10)
                eqSection
            }
            Divider().padding(.vertical, 10)
            devicesSection
            if !model.devices.isEmpty {
                Divider().padding(.vertical, 10)
                multiConnectSection
            }
            Divider().padding(.vertical, 10)
            footer
        }
        .padding(14)
        // fixedSize 锁定纵向为内容高度，避免内部的 Spacer 把面板顶到屏幕外
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 头部：主设备 + 电量

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: model.statusSymbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)

                Text(model.primaryDisplayName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)

                Spacer()

                Circle()
                    .fill(model.primaryIsConnected ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 6, height: 6)
            }

            headerBattery
        }
    }

    @ViewBuilder
    private var headerBattery: some View {
        if model.usesVivoControls, !model.batteryCache.isEmpty {
            HStack(spacing: 14) {
                if let l = model.batteryCache.left {
                    BatteryPill(label: "左", reading: l)
                }
                if let r = model.batteryCache.right {
                    BatteryPill(label: "右", reading: r)
                }
                if let c = model.batteryCache.charging {
                    BatteryPill(label: "仓", reading: c)
                }
            }
        } else if let level = model.bluetooth.primaryBatteryLevel, let summary = level.summary {
            Text(summary)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(level.lowestLevel.map { $0 < 20 } == true ? Color.red : Color.primary)
        } else {
            Text(model.primaryStatusLabel)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 降噪模式

    private func modeSection(_ modes: BluetoothListeningModePresentation) -> some View {
        let cooldownUntil = model.primaryModeCooldownUntil
        let coolingDown = cooldownUntil.map { $0 > Date() } ?? false
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text("降噪模式")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if let until = cooldownUntil, until > Date() {
                    CooldownBadge(until: until)
                        .help("漫步者耳机切换模式后需要等待约 5 秒")
                } else if modes.isFailed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.red)
                        .help("切换失败，已回到设备当前模式")
                }
            }

            HStack(spacing: 6) {
                ForEach(modes.availableModes, id: \.self) { mode in
                    ModeCapsule(
                        mode: mode,
                        selected: modes.selectedMode == mode,
                        pending: modes.isChanging(to: mode)
                            || (modes.selectedMode == mode && modes.isChanging(to: .off)),
                        enabled: !modes.isChanging && !coolingDown
                    ) {
                        model.setPrimaryMode(mode)
                    }
                }
            }
        }
    }

    // MARK: - 漫步者情景模式

    private var eqSection: some View {
        let selected = model.primaryEqMode
        let pending = model.primaryEqPending
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text("情景模式")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if pending != nil {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            HStack(spacing: 6) {
                ForEach(EdifierEqMode.allCases) { mode in
                    EqCapsule(
                        mode: mode,
                        selected: selected == mode,
                        pending: pending == mode,
                        enabled: pending == nil
                    ) {
                        model.setPrimaryEqMode(mode)
                    }
                }
            }
        }
    }

    // MARK: - 蓝牙设备列表
    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Text("蓝牙设备")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                if model.bluetooth.isReading {
                    ProgressView()
                        .controlSize(.mini)
                }

                Spacer()

                Button {
                    model.bluetooth.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .help("刷新蓝牙设备")
            }

            if model.bluetooth.devices.isEmpty {
                Text(model.bluetooth.readFailed ? "读取蓝牙设备失败" : "未发现已配对的蓝牙耳机")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(model.bluetooth.devices) { device in
                            BluetoothDeviceRow(
                                device: device,
                                level: model.bluetooth.batteryLevel(for: device),
                                isPrimary: model.bluetooth.isPrimary(device),
                                action: model.bluetooth.actionState(for: device),
                                onSelect: { model.bluetooth.select(device) },
                                onToggle: { model.bluetooth.toggleConnection(device) }
                            )
                        }
                    }
                }
                .frame(height: min(CGFloat(model.bluetooth.devices.count) * 46, 220))
            }
        }
    }

    // MARK: - vivo 多连接

    private var multiConnectSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("vivo 多连接设备")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            ForEach(model.devices) { d in
                DeviceRow(
                    device: d,
                    isSelf: model.isSelf(d),
                    enabled: model.canControlDevices
                ) {
                    model.toggleDevice(d)
                }
            }
        }
    }

    // MARK: - 底部

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            PanelButton(title: "刷新", symbol: "arrow.clockwise") {
                model.refresh()
            }

            PanelButton(
                title: "开机时启动",
                symbol: model.launchAtLogin ? "checkmark.square" : "square",
                subtitle: model.launchAtLoginNeedsApproval ? "需在系统设置中批准" : nil
            ) {
                model.toggleLaunchAtLogin()
            }

            PanelButton(title: "调试台", symbol: "terminal") {
                model.openDebugConsole?()
            }

            PanelButton(title: "退出 BudsBridge", symbol: "power") {
                model.quit()
            }
        }
    }
}

// MARK: - 子视图

/// 单个部件的电量：`左 83%`，充电中加闪电。
struct BatteryPill: View {
    let label: String
    let reading: BatteryReading

    private var tint: Color {
        if reading.isStale { return .secondary }
        if reading.charging { return .green }
        return reading.level < 20 ? .red : .primary
    }

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text("\(reading.level)%")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(tint)
            if reading.charging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.green)
            }
        }
        .help(reading.isStale ? "\(label)：上次读到的数值，非当前状态" : "")
    }
}

/// 漫步者模式切换后的冷却倒计时。
struct CooldownBadge: View {
    let until: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(ceil(until.timeIntervalSince(context.date))))
            HStack(spacing: 3) {
                Image(systemName: "hourglass")
                Text("\(remaining)s")
            }
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
        }
    }
}

/// 漫步者情景模式（EQ）的胶囊按钮。
struct EqCapsule: View {
    let mode: EdifierEqMode
    let selected: Bool
    let pending: Bool
    let enabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if pending {
                    ProgressView().controlSize(.mini)
                }
                Text(mode.displayName)
                    .font(.system(size: 10.5))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(
                    selected
                        ? Color.accentColor
                        : (hovering ? Color.secondary.opacity(0.2) : Color.secondary.opacity(0.11))
                )
            )
            .foregroundStyle(selected ? Color.white : Color.primary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
    }
}

/// 一个降噪模式的胶囊按钮。
struct ModeCapsule: View {
    let mode: BluetoothListeningMode
    let selected: Bool
    let pending: Bool
    let enabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Group {
                    if pending {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: mode.symbolName)
                            .font(.system(size: 11))
                    }
                }
                .frame(width: 14, height: 14)

                Text(mode.displayName)
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(
                    selected
                        ? Color.accentColor
                        : (hovering ? Color.secondary.opacity(0.2) : Color.secondary.opacity(0.11))
                )
            )
            .foregroundStyle(selected ? Color.white : Color.primary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
    }
}

/// 一台已配对蓝牙耳机的行：点行切换主设备，右侧按钮连接 / 断开。
struct BluetoothDeviceRow: View {
    let device: BluetoothDevice
    let level: BluetoothBatteryLevel?
    let isPrimary: Bool
    let action: BluetoothDevicesModel.DeviceActionState?
    let onSelect: () -> Void
    let onToggle: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onSelect) {
                HStack(spacing: 7) {
                    Image(systemName: device.symbolName)
                        .font(.system(size: 13))
                        .frame(width: 18)
                        .foregroundStyle(device.isConnected ? Color.primary : Color.secondary)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name)
                            .font(.system(size: 11.5, weight: isPrimary ? .semibold : .regular))
                            .lineLimit(1)

                        HStack(spacing: 4) {
                            Circle()
                                .fill(device.isConnected
                                      ? (isPrimary ? Color.accentColor : Color.green)
                                      : Color.secondary.opacity(0.35))
                                .frame(width: 5, height: 5)

                            Text(device.isConnected ? "已连接" : "未连接")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)

                            if let summary = level?.summary {
                                Text("· \(summary)")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    if isPrimary, device.isConnected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(background)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!device.isConnected)
            .help(device.isConnected ? "设为主设备并显示其降噪控制" : device.name)

            Button(action: onToggle) {
                toggleLabel
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(action == .connecting || action == .disconnecting)
            .help(device.isConnected ? "断开 \(device.name)" : "连接 \(device.name)")
        }
        .opacity(device.isConnected ? 1 : 0.65)
        .onHover { hovering = $0 }
    }

    private var background: Color {
        if isPrimary { return Color.accentColor.opacity(0.10) }
        return hovering ? Color.secondary.opacity(0.10) : .clear
    }

    @ViewBuilder
    private var toggleLabel: some View {
        switch action {
        case .connecting, .disconnecting:
            ProgressView().controlSize(.mini)
        case .failed:
            Text("失败")
                .font(.system(size: 9))
                .foregroundStyle(.red)
        case nil:
            Text(device.isConnected ? "断开" : "连接")
                .font(.system(size: 9))
        }
    }
}

/// vivo 多连接设备表中的一行。
struct DeviceRow: View {
    let device: MultiConnectDevice
    let isSelf: Bool
    let enabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Circle()
                    .fill(device.isActive ? Color.green
                          : (device.isConnected ? Color.orange : Color.secondary.opacity(0.35)))
                    .frame(width: 6, height: 6)

                Text(isSelf ? "\(device.name)（本机）" : device.name)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(device.stateLabel)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(hovering && canTap ? Color.secondary.opacity(0.15) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .disabled(!canTap)
        .onHover { hovering = $0 }
        .help(isSelf ? "当前主机，不能断开" : device.macAddress)
    }

    private var canTap: Bool { enabled && !isSelf }
}

/// 面板底部的行式按钮，悬停高亮。
struct PanelButton: View {
    let title: String
    let symbol: String
    var subtitle: String? = nil
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 11))
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: 12))
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(hovering && isEnabled ? Color.secondary.opacity(0.15) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
