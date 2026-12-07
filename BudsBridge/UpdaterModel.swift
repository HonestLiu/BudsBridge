import AppKit
import Combine
import Sparkle

/// Sparkle 更新控制器。
/// 
/// 更新源是 GitHub Releases 上的 `appcast.xml`（见 Info.plist 的 `SUFeedURL`，
/// 固定指向 `releases/latest/download/appcast.xml`）。发布流程由
/// `.github/workflows/release.yml` 使用 Sparkle 官方工具生成并签名 appcast。
@MainActor
final class UpdaterModel: ObservableObject {

    private let controller: SPUStandardUpdaterController

    /// Sparkle 正在检查 / 下载 / 安装时不能再次发起检查。
    @Published private(set) var canCheckForUpdates = false
    /// 是否允许 Sparkle 按计划自动检查更新。
    @Published private(set) var automaticallyChecksForUpdates = false

    private var observations: [NSKeyValueObservation] = []
    private var didStart = false

    init() {
        // 延迟到 applicationDidFinishLaunching 再启动，避免在应用完成启动前
        // 触发更新检查或弹出更新窗口。
        controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )

        let updater = controller.updater
        canCheckForUpdates = updater.canCheckForUpdates
        automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates

        observations = [
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                let value = updater.canCheckForUpdates
                Task { @MainActor [weak self] in
                    self?.canCheckForUpdates = value
                }
            },
            updater.observe(\.automaticallyChecksForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                let value = updater.automaticallyChecksForUpdates
                Task { @MainActor [weak self] in
                    self?.automaticallyChecksForUpdates = value
                }
            },
        ]
    }

    /// 在 `applicationDidFinishLaunching` 后调用，开始按计划自动检查。
    func start() {
        guard !didStart else { return }
        didStart = true
        controller.startUpdater()
    }

    /// 手动检查更新（显示 Sparkle 的标准更新界面）。
    func checkForUpdates() {
        // 先确保 updater 已启动，否则 canCheckForUpdates 为 false。
        start()
        controller.checkForUpdates(nil)
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
    }
}
