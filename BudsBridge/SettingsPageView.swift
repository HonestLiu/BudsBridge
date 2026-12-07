import AppKit
import SwiftUI

/// 设置页面（主窗口一级导航）。
struct SettingsPageView: View {
    @EnvironmentObject var model: AppModel
    @State private var showClearConfirmation = false
    @State private var showLicense = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                generalCard
                appearanceCard
                statisticsCard
                aboutCard
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog(
            "清除所有统计数据？",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("清除", role: .destructive) {
                model.clearStatistics()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("使用时长、电量历史和连接记录将被删除，且无法恢复。")
        }
        .sheet(isPresented: $showLicense) {
            LicenseSheet()
        }
    }

    // MARK: - 头部

    private var header: some View {
        PageHeader("设置", subtitle: "个性 BudsBridge 的外观与统计行为")
            .padding(.bottom, 2)
    }

    // MARK: - 通用

    private var generalCard: some View {
        card("通用", symbol: "gearshape") {
            switchRow(
                "在 Dock 中显示图标",
                isOn: Binding(
                    get: { model.showInDock },
                    set: { model.setShowInDock($0) }
                )
            )

            switchRow(
                "启动时显示主窗口",
                isOn: Binding(
                    get: { model.launchWithMainWindow },
                    set: { model.setLaunchWithMainWindow($0) }
                )
            )

            switchRow(
                "登录时启动",
                isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { _ in model.toggleLaunchAtLogin() }
                )
            )
            if model.launchAtLoginNeedsApproval {
                caption("需要在系统设置 ▸ 通用 ▸ 登录项与扩展中批准。")
            }

            HStack(spacing: 8) {
                Text("关闭窗口时保持菜单栏运行")
                Spacer()
                GlassBadge(text: "始终开启", symbol: "checkmark", tint: .green)
            }
            caption("BudsBridge 是菜单栏应用，关闭主窗口后会继续在菜单栏运行。")

            switchRow(
                "开发者模式",
                isOn: Binding(
                    get: { model.developerMode },
                    set: { model.setDeveloperMode($0) }
                )
            )
            caption("开启后显示调试台与协议日志等开发者内容。")
        }
    }

    // MARK: - 外观

    private var appearanceCard: some View {
        card("外观", symbol: "paintbrush.pointed") {
            GlassSegmentedControl(
                options: AppAppearance.allCases,
                title: { $0.title },
                selection: Binding(
                    get: { model.appearance },
                    set: { model.setAppearance($0) }
                )
            )
            .frame(maxWidth: 360)

            switchRow(
                "菜单栏仅显示耳机图标",
                isOn: Binding(
                    get: { model.menuBarIconOnly },
                    set: { model.setMenuBarIconOnly($0) }
                )
            )
            caption("开启后隐藏电量文字，菜单栏占用宽度更小；鼠标悬停可查看设备与电量。")

            switchRow(
                "面板标题使用紧凑设备名",
                isOn: Binding(
                    get: { model.compactDeviceName },
                    set: { model.setCompactDeviceName($0) }
                )
            )
            caption("开启后「vivo TWS 5」显示为「VivoTws5」；关闭时保持设备原始名称。")

            caption("macOS 26 及以上会自动启用 Liquid Glass 样式。")
        }
    }

    // MARK: - 统计

    private var statisticsCard: some View {
        card("统计", symbol: "chart.bar.xaxis") {
            switchRow(
                "自动记录使用时长",
                isOn: Binding(
                    get: { model.autoRecordUsage },
                    set: { model.setAutoRecordUsage($0) }
                )
            )
            caption("关闭后会结束当前会话，并停止记录新的使用时长与电量。")

            switchRow(
                "保存历史记录",
                isOn: Binding(
                    get: { model.saveUsageHistory },
                    set: { model.setSaveUsageHistory($0) }
                )
            )
            caption("关闭后历史只保留在内存中，退出应用后丢失。")

            Button("清除统计数据", role: .destructive) {
                showClearConfirmation = true
            }
            .buttonStyle(.bordered)
            .padding(.top, 2)
        }
    }

    // MARK: - 关于

    private var aboutCard: some View {
        card("关于", symbol: "info.circle") {
            LabeledContent("版本", value: versionText)

            HStack {
                Text("开源许可证")
                Spacer()
                Button("查看") { showLicense = true }
                    .buttonStyle(.link)
            }

            HStack {
                Text("项目主页")
                Spacer()
                Button("在 GitHub 打开") {
                    NSWorkspace.shared.open(Self.projectURL)
                }
                .buttonStyle(.link)
            }

            switchRow(
                "自动检查更新",
                isOn: Binding(
                    get: { model.updater.automaticallyChecksForUpdates },
                    set: { model.updater.setAutomaticallyChecksForUpdates($0) }
                )
            )
            caption("默认每天检查一次；发现新版本后会提示下载与安装。")

            HStack {
                Text("更新")
                Spacer()
                Button("检查更新…") {
                    model.updater.checkForUpdates()
                }
                .disabled(!model.updater.canCheckForUpdates)
            }
            caption("更新源：GitHub Releases（HonestLiu/BudsBridge）。")
        }
    }

    private static let projectURL = URL(string: "https://github.com/HonestLiu/BudsBridge")!

    // MARK: - 组件

    private func card<Content: View>(
        _ title: String,
        symbol: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassSectionHeader(title, symbol: symbol)
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer(minLength: 16)
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var versionText: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            ?? "1"
        return "\(short) (\(build))"
    }
}

private struct LicenseSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .liquidGlass(
                        RoundedRectangle(cornerRadius: 9, style: .continuous),
                        tint: Color.accentColor.opacity(0.16)
                    )
                Text("开源许可证")
                    .font(.headline)
            }

            Text("""
            BudsBridge 以 GPL-3.0-only 发布。

            项目包含来自 Status Trio（Apache-2.0）、MiBudsClient（GPL-3.0）与 VivoPods（GPL-3.0-only）的代码或协议实现。完整声明见项目根目录的 LICENSE、LICENSES 与 NOTICE。
            """)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)

            Spacer()

            HStack {
                Spacer()
                Button("关闭") { dismiss() }
                    .liquidButtonStyle(prominent: true)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 540, height: 320)
    }
}
