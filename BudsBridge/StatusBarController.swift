import AppKit
import Combine
import SwiftUI

/// 菜单栏控制器：状态栏图标 + 点击弹出的下拉面板。
///
/// 面板用 `NSPopover` 承载 SwiftUI，而不是普通 `NSMenu`：
/// 菜单项在 `isEnabled = false` 时，系统会把 `attributedTitle` 里显式指定的颜色
/// 一并做变灰处理，标题与电量行怎么设都是灰的。改成面板后文字颜色完全可控，
/// 同时保留了「点一下就切降噪 / 选设备」的交互。
@MainActor
final class StatusBarController: NSObject {

    private let model: AppModel
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var cancellables = Set<AnyCancellable>()
    private var mainWindow: NSWindow?
    /// 面板打开期间监听外部点击，点面板外就关掉。
    private var clickMonitor: Any?

    init(model: AppModel) {
        self.model = model
        super.init()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)

        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let hosting = NSHostingController(
            rootView: PanelView().environmentObject(model)
        )
        // 必须显式声明按内容自适应尺寸：默认行为下 NSHostingController 会把
        // SwiftUI 视图拉伸到一个不受约束的高度，面板会超出屏幕，只剩顶部可见。
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting

        model.openMainWindow = { [weak self] in
            self?.openMainWindow()
        }

        model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                // objectWillChange 在赋值前触发，下一个 tick 再读才是新值
                DispatchQueue.main.async { self?.updateTitle() }
            }
            .store(in: &cancellables)

        updateTitle()
    }

    // MARK: - 菜单栏标题

    private func updateTitle() {
        guard let button = statusItem.button else { return }

        // 图标常驻。未连接时显示「—」并保留入口，
        // 否则蓝牙正常但耳机不在附近时，用户既看不到状态也找不到退出/重连的入口。
        statusItem.isVisible = true

        // 仅图标模式使用固定的正方形宽度，避免为标题预留空间。
        let iconOnly = model.menuBarIconOnly
        statusItem.length = iconOnly ? NSStatusItem.squareLength : NSStatusItem.variableLength
        button.imagePosition = iconOnly ? .imageOnly : .imageLeading
        button.imageHugsTitle = !iconOnly

        let needsAttention: Bool
        switch model.state {
        case .bluetoothOff, .unauthorized, .unsupported:
            needsAttention = true
        default:
            needsAttention = false
        }

        if needsAttention {
            button.image = NSImage(
                systemSymbolName: "exclamationmark.triangle",
                accessibilityDescription: "蓝牙不可用"
            )
            button.image?.isTemplate = true
            button.attributedTitle = NSAttributedString(string: "")
            button.toolTip = "蓝牙不可用"
            statusItem.length = NSStatusItem.squareLength
            return
        }

        button.image = NSImage(
            systemSymbolName: model.statusSymbol,
            accessibilityDescription: "蓝牙耳机"
        ) ?? NSImage(
            systemSymbolName: "airpods.gen3",
            accessibilityDescription: "蓝牙耳机"
        )
        button.image?.isTemplate = true

        let statusText = model.statusText.trimmingCharacters(in: .whitespacesAndNewlines)
        button.toolTip = "\(model.deviceTitle) · \(statusText)"

        if iconOnly {
            button.attributedTitle = NSAttributedString(string: "")
            return
        }

        let color: NSColor = model.statusIsLow ? .systemRed : .labelColor
        button.attributedTitle = NSAttributedString(
            string: statusText,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: color,
            ]
        )
        // 按实际内容收紧状态栏项，避免系统为标题预留过宽的尾部空白。
        statusItem.length = max(24, ceil(button.fittingSize.width) + 10)
    }

    // MARK: - 面板开关

    /// 调试用：启动后直接展开面板，便于验证 SwiftUI 层级。
    func openPanelForDebugging() {
        openPanel()
        if ProcessInfo.processInfo.environment["BUDSBRIDGE_VERBOSE"] == "1" {
            print("面板已展开：\(popover.isShown)")
            fflush(stdout)
        }
    }

    @objc private func togglePanel() {
        popover.isShown ? closePanel() : openPanel()
    }

    private func openPanel() {
        guard let button = statusItem.button else { return }

        // 打开时刷新一次，保证看到的是最新电量
        if model.state.isReady {
            model.refresh()
        }
        // 自启状态可能被用户在系统设置里改过，每次打开都重新读
        model.launchAtLogin = LoginItem.isEnabled
        model.launchAtLoginNeedsApproval = LoginItem.requiresApproval

        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // NSPopover 会创建独立窗口，不会自动继承 NSApp.appearance；
        // 手动同步，使「外观」设置对下拉面板同样生效。
        popover.contentViewController?.view.window?.appearance = NSApp.appearance

        // 兜底关闭：.transient 在点击其它 App 的菜单栏项时不一定会自动收起。
        //
        // 用 global monitor（只收本 App 之外的点击），所以面板内按钮不受影响；
        // 但状态栏按钮自身的点击也会到这里，若直接关闭会与 togglePanel 打架
        // （一次点击先被这里关掉、再被 toggle 打开），因此显式排除状态栏所在区域。
        clickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            Task { @MainActor in
                guard let self else { return }
                // 全局监听拿到的事件没有关联窗口，locationInWindow 即屏幕坐标
                let screenPoint = event.locationInWindow
                if let buttonFrame = self.statusItem.button?.window?.frame,
                   buttonFrame.contains(screenPoint) {
                    return  // 点在状态栏图标上，交给 togglePanel 处理
                }
                self.closePanel()
            }
        }
    }

    private func closePanel() {
        popover.performClose(nil)
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
    }

    // MARK: - 主窗口

    /// 打开 SwiftUI 主窗口。窗口关闭后应用仍留在菜单栏。
    private func openMainWindow() {
        closePanel()

        if let win = mainWindow {
            win.deminiaturize(nil)
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = MainShellView().environmentObject(model)
        let hosting = NSHostingController(rootView: view)
        let tall = ProcessInfo.processInfo.environment["BUDSBRIDGE_WINDOW_TALL"] == "1"
        let height: CGFloat = tall ? 2600 : 760
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "BudsBridge"
        win.toolbarStyle = .unified
        win.contentViewController = hosting
        win.minSize = NSSize(width: 900, height: 620)
        // 设置 contentViewController 时，AppKit 会把窗口收缩到 SwiftUI 内容的
        // 适配尺寸，覆盖上面的 contentRect；这里显式恢复默认窗口大小。
        win.setContentSize(NSSize(width: 1100, height: height))
        if tall, let screen = NSScreen.main {
            win.setFrameTopLeftPoint(
                NSPoint(x: screen.visibleFrame.minX + 180, y: screen.visibleFrame.maxY)
            )
        } else {
            win.center()
        }
        win.isReleasedWhenClosed = false
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        mainWindow = win

        if let raw = ProcessInfo.processInfo.environment["BUDSBRIDGE_WINDOW_SCROLL"],
           let offset = Double(raw) {
            for delay in [0.8, 1.6] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak win] in
                    guard let win,
                          let scroll = Self.firstScrollView(in: win.contentView) else { return }
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
        }

        if ProcessInfo.processInfo.environment["BUDSBRIDGE_VERBOSE"] == "1" {
            print("主窗口已打开：\(win.frame) toolbar=\(win.toolbar != nil)")
            fflush(stdout)
        }
    }

    /// 打开主窗口（供 AppDelegate 的 Dock 图标点击与菜单使用）。
    func showMainWindow() {
        openMainWindow()
    }

    /// 调试用：启动后打开主窗口，便于验证 SwiftUI 层级。
    func openMainWindowForDebugging() {
        openMainWindow()
        if ProcessInfo.processInfo.environment["BUDSBRIDGE_VERBOSE"] == "1" {
            print("主窗口已打开：\(mainWindow?.isVisible == true)")
            fflush(stdout)
        }
    }

    // MARK: - 调试台
}

extension StatusBarController {
    /// 调试截图用：找到窗口里第一个 NSScrollView 以设置滚动位置。
    fileprivate static func firstScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView { return scroll }
        for subview in view.subviews {
            if let found = firstScrollView(in: subview) { return found }
        }
        return nil
    }
}

// MARK: - NSPopoverDelegate

extension StatusBarController: NSPopoverDelegate {
    /// 面板因点击外部自动收起时，同步移除全局点击监听，避免监听器残留。
    func popoverDidClose(_ notification: Notification) {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
    }
}
