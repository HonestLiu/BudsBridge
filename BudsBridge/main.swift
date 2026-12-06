import AppKit
import SwiftUI

/// 纯 AppKit 入口。
///
/// 不用 SwiftUI 的 `MenuBarExtra`：需求是点一下菜单栏就能直接切降噪 / 选设备，
/// 原生状态栏按钮 + 自定义下拉面板最贴合这个交互，也不必先展开一个普通窗口。
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var statusBar: StatusBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Info.plist 里 LSUIElement 已置为 true（纯状态栏、无 Dock 图标），
        // 这里再兜一层，保证从终端直接运行可执行文件时行为一致。
        NSApp.setActivationPolicy(.accessory)

        model = AppModel()
        statusBar = StatusBarController(model: model)

        if ProcessInfo.processInfo.environment["BUDSBRIDGE_VERBOSE"] == "1" {
            print("登录项状态：enabled=\(LoginItem.isEnabled) "
                  + "requiresApproval=\(LoginItem.requiresApproval)")
            fflush(stdout)
        }

        if ProcessInfo.processInfo.environment["BUDSBRIDGE_SHOW_PANEL"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.statusBar.openPanelForDebugging()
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
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }
}

let delegate = AppDelegate()
let app = NSApplication.shared
app.delegate = delegate
app.run()
