import AppKit
import SwiftUI

/// 主窗口：原生 NavigationSplitView 侧栏 + 内容区。
struct MainShellView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            MainSidebar()
                .environmentObject(model)
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
        } detail: {
            MainDetailView()
                .environmentObject(model)
                .background {
                    ZStack {
                        Color(nsColor: .windowBackgroundColor)
                        LinearGradient(
                            colors: [
                                Color.accentColor.opacity(0.07),
                                Color.accentColor.opacity(0.02),
                                .clear,
                            ],
                            startPoint: .topTrailing,
                            endPoint: .bottomLeading
                        )
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .navigationTitle("BudsBridge")
        .toolbar { toolbar }
        .onAppear {
            model.launchAtLogin = LoginItem.isEnabled
            model.launchAtLoginNeedsApproval = LoginItem.requiresApproval
            model.refresh()
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                model.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("刷新设备")

            Menu {
                Button("使用统计") { model.navigate(to: .statistics) }
                Button("设置…") { model.navigate(to: .settings) }
                if model.developerMode {
                    Button("调试台") { model.navigate(to: .debug) }
                }
                Divider()
                Button("退出 BudsBridge") { model.quit() }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .help("更多操作")
        }
    }
}

// MARK: - 侧栏

private struct MainSidebar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            appHeader
            List(selection: selectionBinding) {
                Section {
                    if model.bluetooth.devices.isEmpty {
                        Text(model.bluetooth.readFailed ? "读取蓝牙设备失败" : "没有已配对设备")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.bluetooth.devices) { device in
                            SidebarDeviceRow(device: device)
                                .tag(MainRoute.device(device.normalizedAddress))
                                .contextMenu {
                                    if device.isConnected {
                                        Button("断开连接") {
                                            model.bluetooth.toggleConnection(device)
                                        }
                                    } else {
                                        Button("连接") {
                                            model.bluetooth.toggleConnection(device)
                                        }
                                    }
                                    Button("刷新状态") { model.bluetooth.refresh() }
                                    Button("查看设备信息") {
                                        model.navigate(to: .device(device.normalizedAddress))
                                    }
                                }
                        }
                    }
                } header: {
                    HStack {
                        Text("我的设备")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            model.bluetooth.refresh()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .help("刷新设备")
                    }
                }

                Section {
                    Label("概览", systemImage: "rectangle.stack")
                        .tag(MainRoute.overview)
                    Label("使用统计", systemImage: "chart.bar.xaxis")
                        .tag(MainRoute.statistics)
                    if model.developerMode {
                        Label("调试台", systemImage: "terminal")
                            .tag(MainRoute.debug)
                    }
                } header: {
                    Text("功能")
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.sidebar)

            Divider()
                .opacity(0.5)

            Button {
                model.navigate(to: .settings)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape")
                        .frame(width: 16)
                    Text("设置")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .liquidGlass(
                RoundedRectangle(cornerRadius: 10, style: .continuous),
                tint: model.router.route == .settings
                    ? Color.accentColor.opacity(0.22)
                    : nil,
                interactive: true
            )
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
    }

    // MARK: - 品牌头部

    private var appHeader: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.cyan.opacity(0.85)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "airpods.gen3")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5)
            )
            .shadow(color: Color.accentColor.opacity(0.30), radius: 5, y: 2)

            VStack(alignment: .leading, spacing: 1) {
                Text("BudsBridge")
                    .font(.system(size: 13, weight: .semibold))
                Text(headerSubtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private var headerSubtitle: String {
        if let device = model.bluetooth.primaryDevice, device.isConnected {
            return device.name
        }
        if model.bluetooth.devices.isEmpty {
            return "菜单栏耳机控制"
        }
        return "\(model.bluetooth.devices.count) 台已配对设备"
    }

    private var selectionBinding: Binding<MainRoute?> {
        Binding(
            get: {
                if case .settings = model.router.route { return nil }
                return model.router.route
            },
            set: { newValue in
                guard let newValue else { return }
                model.navigate(to: newValue)
                if case .device(let key) = newValue,
                   let device = model.bluetooth.devices.first(where: {
                       $0.normalizedAddress == key
                   }),
                   device.isConnected {
                    model.bluetooth.select(device)
                }
            }
        )
    }
}

private struct SidebarDeviceRow: View {
    @EnvironmentObject var model: AppModel
    let device: BluetoothDevice

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: device.symbolName)
                .font(.system(size: 15))
                .frame(width: 22)
                .foregroundStyle(device.isConnected ? Color.primary : Color.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                    Text(statusLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            if let action = model.bluetooth.actionState(for: device) {
                switch action {
                case .connecting, .disconnecting:
                    ProgressView().controlSize(.mini)
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            } else if let text = batteryText {
                Text(text)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.10), in: Capsule())
            }
        }
        .padding(.vertical, 2)
        .opacity(device.isConnected ? 1 : 0.72)
    }

    private var statusColor: Color {
        if let action = model.bluetooth.actionState(for: device) {
            switch action {
            case .connecting, .disconnecting: return .accentColor
            case .failed: return .red
            }
        }
        return device.isConnected ? .green : .secondary.opacity(0.4)
    }

    private var statusLabel: String {
        if let action = model.bluetooth.actionState(for: device) {
            switch action {
            case .connecting: return "连接中…"
            case .disconnecting: return "断开中…"
            case .failed: return "连接失败"
            }
        }
        return device.isConnected ? "已连接" : "未连接"
    }

    private var batteryText: String? {
        guard let level = model.bluetooth.batteryLevel(for: device) else { return nil }
        if let left = level.left, let right = level.right {
            return "L\(left) R\(right)"
        }
        if let main = level.main { return "\(main)%" }
        if let caseLevel = level.caseLevel { return "仓\(caseLevel)%" }
        return nil
    }
}

// MARK: - 内容路由

struct MainDetailView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        switch model.router.route {
        case .overview:
            if let device = model.bluetooth.primaryDevice {
                DeviceDetailPage(device: device)
            } else {
                EmptyStateView(hasPairedDevices: !model.bluetooth.devices.isEmpty)
            }
        case .device(let key):
            if let device = model.bluetooth.devices.first(where: {
                $0.normalizedAddress == key
            }) {
                DeviceDetailPage(device: device)
            } else {
                EmptyStateView(hasPairedDevices: !model.bluetooth.devices.isEmpty)
            }
        case .statistics:
            StatisticsPageView()
        case .debug:
            if model.developerMode {
                DebugPageView()
            } else {
                EmptyStateView(hasPairedDevices: !model.bluetooth.devices.isEmpty)
            }
        case .settings:
            SettingsPageView()
        }
    }
}

// MARK: - 空状态

struct EmptyStateView: View {
    @EnvironmentObject var model: AppModel
    let hasPairedDevices: Bool

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "airpods.gen3")
                .font(.system(size: 34, weight: .light))
                .frame(width: 88, height: 88)
                .foregroundStyle(.secondary)
                .liquidGlass(
                    Circle(),
                    tint: Color.accentColor.opacity(0.14)
                )

            VStack(spacing: 6) {
                Text(hasPairedDevices ? "尚未连接耳机" : "没有发现设备")
                    .font(.title2.weight(.semibold))

                Text(hasPairedDevices
                     ? "从左侧设备列表选择耳机，开始管理你的聆听体验。"
                     : "请先在 macOS 蓝牙设置中配对你的耳机。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                Button("刷新设备") { model.bluetooth.refresh() }
                    .liquidButtonStyle(prominent: true)

                if !hasPairedDevices {
                    Button("打开蓝牙设置") { openBluetoothSettings() }
                        .liquidButtonStyle()
                }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 44)
        .padding(.vertical, 40)
        .frame(maxWidth: 440)
        .glassCard(cornerRadius: 30)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
