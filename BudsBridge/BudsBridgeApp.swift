import AppKit
import SwiftUI

/// SwiftUI 应用入口。
///
/// 菜单栏图标与自定义下拉面板仍由 AppKit 的 `NSStatusItem` 承载，主窗口与调试台
/// 也继续使用独立 `NSWindow`；应用生命周期、主菜单和设置窗口交给 SwiftUI。
@main
struct BudsBridgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") {
                    appDelegate.openSettingsFromMenu()
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandMenu("耳机") {
                Button("主窗口") {
                    appDelegate.openMainWindowFromMenu()
                }
                .keyboardShortcut("0")

                Button("刷新") {
                    appDelegate.refreshFromMenu()
                }
                .keyboardShortcut("r")

                Button("使用统计") {
                    appDelegate.openUsageStatsFromMenu()
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var statusBar: StatusBarController!
    /// 启动瞬间切换为 regular 会触发一次 reopen；此时不应自动打开主窗口。
    /// 启动完成后才接受 Dock 图标点击。
    private var acceptsDockReopen = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 菜单栏应用只允许一个实例：重复实例会出现两个状态栏图标，也可能触发
        // 系统的 Process Instance Registry / Shortcuts 重新注册日志。
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if let existing = others.first {
                existing.activate(options: [.activateIgnoringOtherApps])
                NSApp.terminate(nil)
                return
            }
        }

        // Info.plist 里 LSUIElement 为 true，应用默认作为纯菜单栏应用启动；
        // 用户可在设置中开启「在 Dock 中显示图标」，这里按持久化设置覆盖激活策略。
        NSApp.setActivationPolicy(model.showInDock ? .regular : .accessory)
        model.applyAppearance()

        statusBar = StatusBarController(model: model)

        // 开始 Sparkle 的定时检查更新（SUFeedURL 指向 GitHub Releases）。
        model.updater.start()

        if ProcessInfo.processInfo.environment["BUDSBRIDGE_VERBOSE"] == "1" {
            print("登录项状态：enabled=\(LoginItem.isEnabled) "
                  + "requiresApproval=\(LoginItem.requiresApproval) "
                  + "Dock=\(model.showInDock) 启动显示主窗口=\(model.launchWithMainWindow)")
            fflush(stdout)
        }

        if model.launchWithMainWindow {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.statusBar.showMainWindow()
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.acceptsDockReopen = true
        }

        if ProcessInfo.processInfo.environment["BUDSBRIDGE_SHOW_PANEL"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.statusBar.openPanelForDebugging()
            }
        }

        if ProcessInfo.processInfo.environment["BUDSBRIDGE_SHOW_MAIN_WINDOW"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.statusBar.openMainWindowForDebugging()
            }
        }

        if ProcessInfo.processInfo.environment["BUDSBRIDGE_SHOW_USAGE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.model.showRoute(.statistics)
            }
        }

        if let raw = ProcessInfo.processInfo.environment["BUDSBRIDGE_ROUTE"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self else { return }
                switch raw {
                case "statistics": self.model.showRoute(.statistics)
                case "settings": self.model.showRoute(.settings)
                case "debug": self.model.showRoute(.debug)
                default: self.model.showRoute(.overview)
                }
            }
        }

        if ProcessInfo.processInfo.environment["BUDSBRIDGE_EDIFIER_PROBE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.model.probeEdifier()
            }
        }

        if let connect = ProcessInfo.processInfo.environment["BUDSBRIDGE_EDIFIER_CONNECT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                self?.model.debugSetEdifierConnected(connect != "0")
            }
        }

        if let raw = ProcessInfo.processInfo.environment["BUDSBRIDGE_EDIFIER_SET"],
           let mode = UInt8(raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.model.debugSetEdifierMode(mode)
            }
        }

        if ProcessInfo.processInfo.environment["BUDSBRIDGE_EDIFIER_COOLDOWN_TEST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.model.debugTestEdifierCooldown()
            }
        }

        if let raw = ProcessInfo.processInfo.environment["BUDSBRIDGE_EDIFIER_EQ"],
           let mode = UInt8(raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.model.debugSetEdifierEq(mode)
            }
        }

        if let connect = ProcessInfo.processInfo.environment["BUDSBRIDGE_REDMI_CONNECT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                self?.model.debugSetRedmiConnected(connect != "0")
            }
        }

        if ProcessInfo.processInfo.environment["BUDSBRIDGE_REDMI_MOCK"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                guard let device = self.model.bluetooth.devices.first(where: \.isRedmiAudio) else {
                    print("REDMI 调试：设备列表中未找到 Redmi / Xiaomi")
                    fflush(stdout)
                    return
                }
                self.model.bluetooth.listeningModes.debugInjectRedmiSnapshot(for: device)
                self.model.showRoute(.device(device.normalizedAddress))
            }
        }

        if ProcessInfo.processInfo.environment["BUDSBRIDGE_REDMI_PROBE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
                self?.model.debugProbeRedmi()
            }
        }

        if let raw = ProcessInfo.processInfo.environment["BUDSBRIDGE_REDMI_EQ"],
           let profile = UInt8(raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
                self?.model.debugSetRedmiEq(profile)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }

    /// 点击 Dock 图标时把主窗口带回前台。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard acceptsDockReopen else { return false }
        statusBar.showMainWindow()
        return true
    }

    // MARK: - SwiftUI 菜单动作

    func openMainWindowFromMenu() {
        model.showRoute(.overview)
    }

    func refreshFromMenu() {
        model.refresh()
    }

    func openUsageStatsFromMenu() {
        model.showRoute(.statistics)
    }

    func openSettingsFromMenu() {
        model.showRoute(.settings)
    }
}
