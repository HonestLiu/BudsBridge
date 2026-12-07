import SwiftUI

/// 状态栏下拉面板。
///
/// 面板以「当前主设备」为中心：顶部是设备名与电量，中间是该设备支持的降噪
/// 模式（vivo GAIA、AirPods CoreAudio、HUAWEI / Redmi / OPPO 厂商 SPP 都归一到
/// 同一组玻璃胶囊按钮），下面是所有已配对的蓝牙耳机，可直接连接 / 断开或切换主设备。
struct PanelView: View {
    @EnvironmentObject var model: AppModel
    @State private var ancLevelDraft: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let modes = model.primaryModes, modes.availableModes.count >= 2 {
                sectionDivider
                modeSection(modes)
            }
            ancStrengthSection
            if model.hasPrimaryEq, model.primaryModes != nil {
                sectionDivider
                eqSection
            }
            sectionDivider
            devicesSection
            sectionDivider
            footer
        }
        .padding(16)
        // fixedSize 锁定纵向为内容高度，避免内部的 Spacer 把面板顶到屏幕外
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
        // NSPopover 的玻璃背景会透出桌面颜色，铺一层厚材质保证文字对比度
        .background(.thickMaterial)
    }

    private var sectionDivider: some View {
        Divider()
            .opacity(0.45)
    }

    // MARK: - 头部：主设备 + 电量

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: model.statusSymbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(model.primaryIsConnected ? Color.accentColor : Color.secondary)
                .frame(width: 38, height: 38)
                .liquidGlass(
                    RoundedRectangle(cornerRadius: 11, style: .continuous),
                    tint: (model.primaryIsConnected ? Color.accentColor : Color.secondary)
                        .opacity(0.14)
                )

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(model.primaryDisplayName)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)

                    StatusDot(
                        color: model.primaryIsConnected
                            ? .green
                            : Color.secondary.opacity(0.4),
                        pulsing: model.primaryIsConnected
                    )
                }

                headerBattery
            }

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var headerBattery: some View {
        if model.usesVivoControls, !model.batteryCache.isEmpty {
            GlassGroup(spacing: 5) {
                HStack(spacing: 5) {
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
            }
        } else if let level = model.bluetooth.primaryBatteryLevel, let summary = level.summary {
            let isLow = level.lowestLevel.map { $0 < 20 } == true
            Text(summary)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(isLow ? Color.red : Color.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .liquidGlass(
                    Capsule(style: .continuous),
                    tint: isLow ? Color.red.opacity(0.14) : nil
                )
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
        let order: [BluetoothListeningMode] = [.noiseCancellation, .transparency, .adaptive, .off]
        var available = modes.availableModes
        if !available.contains(.off) { available.append(.off) }
        let options = order.filter { available.contains($0) }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                sectionLabel("聆听模式")
                Spacer()
                if let until = cooldownUntil, until > Date() {
                    CooldownBadge(until: until)
                        .help("漫步者耳机切换模式后需要等待约 5 秒")
                } else if modes.isFailed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.red)
                        .help("切换失败，已回到设备当前模式")
                } else if modes.isChanging {
                    ProgressView().controlSize(.mini)
                }
            }

            GlassSegmentedControl(
                options: options,
                compact: true,
                title: { $0.displayName },
                icon: { $0.symbolName },
                selection: Binding<BluetoothListeningMode?>(
                    get: { modes.selectedMode },
                    set: { newValue in
                        guard let newValue else { return }
                        model.setPrimaryListeningMode(newValue)
                    }
                )
            )
            .disabled(modes.isChanging || coolingDown)
            .opacity(modes.isChanging || coolingDown ? 0.6 : 1)
        }
    }

    // MARK: - 情景模式 / EQ

    /// 小米 / Redmi 主设备在降噪模式下显示强度滑杆。
    @ViewBuilder
    private var ancStrengthSection: some View {
        if let primary = model.bluetooth.primaryDevice,
           primary.isRedmiAudio,
           let details = model.redmiDetails(for: primary),
           details.mode == .cancellation,
           details.configs[RedmiConfig.noiseLevel] != nil {
            let maxLevel = model.redmiAncLevelMax(for: primary)
            let level = min(Int(details.ancLevel ?? 5), maxLevel)
            let pending = model.isRedmiConfigPending(RedmiConfig.noiseLevel, for: primary)

            VStack(alignment: .leading, spacing: 8) {
                sectionDivider
                HStack(spacing: 4) {
                    sectionLabel("降噪强度")
                    Spacer()
                    Text("\(Int((ancLevelDraft ?? Double(level)).rounded()))")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { ancLevelDraft ?? Double(level) },
                        set: { ancLevelDraft = $0 }
                    ),
                    in: 0...Double(maxLevel),
                    step: 1
                ) { editing in
                    guard !editing, let committed = ancLevelDraft else { return }
                    ancLevelDraft = nil
                    model.setRedmiAncLevel(UInt8(committed.rounded()), for: primary)
                }
                .controlSize(.small)
                .disabled(pending)
            }
        }
    }

    private var eqSection: some View {
        let options = model.primaryEqOptions
        let pending = model.primaryEqPendingSelection
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                sectionLabel("音效")
                Spacer()
                if pending != nil {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            GlassChoiceButtons(
                options: options,
                title: { $0.name },
                compact: true,
                selection: Binding<EqOption?>(
                    get: {
                        guard let id = model.primaryEqSelection else { return nil }
                        return options.first { $0.id == id }
                    },
                    set: { option in
                        guard let option else { return }
                        model.setPrimaryEqOption(option.id)
                    }
                )
            )
            .disabled(pending != nil)
            .opacity(pending != nil ? 0.7 : 1)
        }
    }

    // MARK: - 蓝牙设备列表

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                sectionLabel("蓝牙设备")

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
                .buttonStyle(.borderless)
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

    // MARK: - 底部

    private var footer: some View {
        GlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                GlassIconButton(symbol: "macwindow", help: "主界面") {
                    model.showRoute(.overview)
                }

                GlassIconButton(symbol: "chart.bar.xaxis", help: "使用统计") {
                    model.showRoute(.statistics)
                }

                GlassIconButton(symbol: "gearshape", help: "设置") {
                    model.showRoute(.settings)
                }

                GlassIconButton(symbol: "arrow.clockwise", help: "刷新") {
                    model.refresh()
                }

                Spacer(minLength: 4)

                GlassIconButton(symbol: "power", help: "退出 BudsBridge") {
                    model.quit()
                }
            }
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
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
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text("\(reading.level)%")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
            if reading.charging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .liquidGlass(Capsule(style: .continuous))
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
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(background)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!device.isConnected)
            .help(device.isConnected ? "设为主设备并显示其降噪控制" : device.name)

            Button(action: onToggle) {
                toggleLabel
            }
            .liquidButtonStyle()
            .controlSize(.mini)
            .disabled(action == .connecting || action == .disconnecting)
            .help(device.isConnected ? "断开 \(device.name)" : "连接 \(device.name)")
        }
        .opacity(device.isConnected ? 1 : 0.65)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    private var background: Color {
        if isPrimary && device.isConnected {
            return Color.accentColor.opacity(hovering ? 0.18 : 0.12)
        }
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
