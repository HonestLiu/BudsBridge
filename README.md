# BudsBridge

macOS 菜单栏上的蓝牙耳机控制台，支持 vivo / iQOO、AirPods、漫步者、小米 / Redmi，以及 HUAWEI、OPPO / OnePlus / realme 等品牌的降噪控制。

应用常驻状态栏，右侧显示当前主设备的电量（如 `L100 R100` 或 `85%`）。点击图标弹出下拉面板：

- **降噪控制**：降噪 / 通透 / 关闭 / 自适应（按设备实际支持的模式显示）
  - vivo / iQOO：GAIA GATT 私有协议
  - AirPods：CoreAudio 的 `lstm` / `lsms` 私有属性
  - HUAWEI FreeBuds：厂商 SPP 协议
  - 漫步者（EDIFIER，W820NB 双金标版等）：BLE GATT 私有协议，支持降噪三档、情景模式（经典 / 流行 / 古典 / 摇滚）与电量读取；切换降噪后 5 秒内按钮会禁用，避免频繁切换
  - 小米 / Redmi（Redmi Buds、Xiaomi Buds 系列）：FD2D / RCSP 私有 SPP 协议，支持降噪三档、按型号提供的情景模式（EQ 预设）与左右 / 仓电量；目前仅覆盖 FD2D（MIUI SPP）命令认证通道，低延迟模式与触控手势暂未接入
  - OPPO / OnePlus / realme：OPO v1 厂商 SPP 协议
- **情景模式（EQ）**：漫步者 经典 / 流行 / 古典 / 摇滚；小米 / Redmi 按型号提供（如 Redmi Buds 5 的 默认 / 高音 / 低音 / 人声）
- **蓝牙设备列表**：列出所有已配对的音频设备，显示连接状态与电量（左 / 右 / 仓或单声道），可直接连接 / 断开；漫步者电量通过其 BLE 控制通道读取
- **主设备切换**：点击任意已连接设备，菜单栏与降噪控制跟随该设备；默认跟随系统当前音频输出
- 底部玻璃图标按钮：主界面、使用统计、设置、刷新、退出

耳机未连接时图标仍保留（显示 `—`），蓝牙关闭或未授权时图标变为警告符号。

## 主窗口

从状态栏面板的「主界面」或菜单栏 **BudsBridge ▸ 主窗口**（`⌘0`）打开，默认 1100 × 760（最小 900 × 620），使用原生 `NavigationSplitView` 三栏结构与统一工具栏：

- **侧栏**：上方「我的设备」列出全部已配对耳机（图标、名称、连接状态、左右 / 仓电量），右键可 连接 / 断开连接 / 刷新状态 / 查看设备信息；下方「功能」为 概览 / 使用统计 / 调试台（调试台需开启开发者模式）；底部齿轮进入设置
- **耳机详情**：玻璃卡片式布局，电量（左 / 右 / 仓环形表盘、SF Symbols 与语义颜色，读不到时显示「未知」）、聆听模式玻璃分段控件、音效（情景模式）玻璃选项按钮、vivo 多连接设备管理（查看 / 连接 / 断开）、可折叠的设备信息（MAC 可复制）、本次连接与今日 / 本周使用摘要
- **使用统计**：今日 / 本周 / 本月 / 年度范围切换，四个大数字指标、最近 7 天趋势图（悬停查看数值）、设备横向对比、连接记录，以及电量统计、使用日历、连接历史三个子页面。统计不再打开独立窗口
- **设置**：通用（Dock 图标、启动时显示主窗口、开机时启动、关闭窗口后保持菜单栏运行、开发者模式）、外观（跟随系统 / 浅色 / 深色、仅图标菜单栏、紧凑设备名）、统计（自动记录、保存历史、清除数据）、关于（版本、开源许可）
- **调试台**：仅在设置中开启开发者模式后显示，提供收发帧过滤、搜索、自动滚动、复制与原始帧发送

界面遵循 macOS 26 的 Liquid Glass 语言：macOS 26 及以上自动使用系统玻璃效果（`.glassEffect`、`GlassEffectContainer`、`.buttonStyle(.glass)`），更旧的系统回退到 `.regularMaterial` 与细描边；内容区使用自适应明暗的柔性渐变背景，不引入第三方 UI 框架。

## 运行

用 Xcode 打开 `BudsBridge.xcodeproj`，选择 `BudsBridge` scheme 运行即可。

首次启动会请求蓝牙权限，允许后即可发现已配对的耳机。

- `LSUIElement = true`：默认纯状态栏应用，无 Dock 图标；可在设置中开启 Dock 图标
- 已关闭 App Sandbox：CoreBluetooth、IOBluetooth 与 `system_profiler` 需要该权限
- 调试日志：设置环境变量 `BUDSBRIDGE_VERBOSE=1` 后从终端运行可执行文件，可看到 vivo GAIA 收发包及蓝牙设备列表
- 调试主窗口：`BUDSBRIDGE_SHOW_MAIN_WINDOW=1` 启动后自动打开主窗口；`BUDSBRIDGE_SHOW_PANEL=1` 自动弹出状态栏面板
- 调试页面：`BUDSBRIDGE_ROUTE=statistics|settings|debug|overview` 指定启动后打开的主窗口页面
- 调试统计：`BUDSBRIDGE_SHOW_USAGE=1` 打开主窗口的「使用统计」页；
  `BUDSBRIDGE_STATS_TAB=usage|battery|calendar|connections` 指定初始子页面

## 设置

菜单栏面板底部「设置」、主窗口侧栏底部齿轮，或菜单栏 **BudsBridge ▸ 设置…**（`⌘,`）打开主窗口内的设置页：

- **在 Dock 中显示图标**（默认关闭）：关闭时只作为菜单栏应用运行；开启后出现在 Dock，点击 Dock 图标会打开主窗口
- **启动时显示主窗口**（默认关闭，即静默启动）：开启后启动即显示主窗口
- **开机时启动**：登录 macOS 后自动运行；是否显示主窗口由上面的设置决定
- **关闭窗口后保持菜单栏运行**：关闭主窗口不会退出应用，状态栏图标继续工作
- **开发者模式**（默认关闭）：开启后侧栏与工具栏才显示调试台入口
- **外观**：跟随系统 / 浅色 / 深色，即时生效
- **菜单栏仅显示耳机图标**（默认关闭）：隐藏电量文字，只保留图标，进一步缩短菜单栏占用宽度；悬停可查看设备与电量
- **紧凑设备名**（默认关闭）：开启后面板标题会去掉空格并调整大小写（如「vivo TWS 5」→「VivoTws5」）；关闭时保持设备原始名称
- **统计**：自动记录使用时长、保存历史记录到本机、清除全部统计数据（需要确认）

设置持久化在 UserDefaults（bundle id `com.ryumako.budsbridge`）中。

## 统计

状态栏面板「使用统计」、主窗口侧栏「使用统计」或快捷键 `⇧⌘U` 打开主窗口内的统计页，包含四个子页面：

**使用时长**
- 今日 / 本周 / 本月 / 年度累计连接时长
- 当前单次连接持续时间
- 最近 7 天每日趋势（悬停显示数值）
- 不同耳机使用时长对比（可切换统计周期）

**电量统计**
- 电量变化历史与电量曲线
- 单小时耗电量估算（%/小时）与剩余可用时间
- 不同耳机续航对比
- 满电（≥95%）到低电量（≤20%）的完整使用记录

**使用日历**
- 每日佩戴时长
- 使用频率（次/天）
- 连续使用天数
- 最长单次 / 最长单日记录
- 每月热力图与最近 12 周热力图

**连接历史**
- 每次连接 / 断开的时间与持续时长
- 连接失败记录（仅记录应用内发起的失败尝试）
- 蓝牙断连次数
- 不同设备切换记录

统计定义与数据：

- 使用时长 = 耳机与 Mac 保持连接的时间；应用退出时结束当前会话
- 电量只在耳机连接期间采样：变化时立即记录，长时间不变时每 15 分钟补一个心跳点
- 数据仅保存在本机 `~/Library/Application Support/BudsBridge/`：
  - `usage.json`（连接会话）
  - `battery-history.json`（电量采样）
  - `connection-failures.json`（连接失败）
- 应用未运行时不会统计，建议在设置中开启「开机时启动」
- 漫步者调试：`BUDSBRIDGE_EDIFIER_PROBE=1` 直接探测 BLE 控制通道（无需先连接音频），
  `BUDSBRIDGE_EDIFIER_CONNECT=1|0` 连接 / 断开漫步者耳机
- 小米 / Redmi 调试：`BUDSBRIDGE_REDMI_CONNECT=1|0` 连接 / 断开，
  `BUDSBRIDGE_REDMI_PROBE=1` 读取降噪 / EQ / 电量，`BUDSBRIDGE_REDMI_EQ=<预设 ID>` 切换 EQ

## 结构

```
BudsBridge/
├── BudsBridgeApp.swift          SwiftUI App 入口 + AppDelegate（NSStatusItem）
├── StatusBarController.swift    状态栏图标 + 下拉面板 + 主窗口（NSHostingController）
├── MainShellView.swift          主窗口外壳：NavigationSplitView 侧栏 / 详情路由 / 工具栏
├── DesignSystem.swift           Liquid Glass 兼容层、玻璃卡片 / 分段控件与渐变背景
├── DeviceDetailPage.swift       耳机详情页（电量环 / 聆听模式 / 音效 / 多连接 / 设备信息）
├── StatisticsPageView.swift     统计页（四个子页面 + 趋势图与设备对比）
├── SettingsPageView.swift       设置页（通用 / 外观 / 统计 / 关于）
├── DebugPageView.swift          调试台（开发者模式）
├── PanelView.swift              面板 UI（设备 / 降噪 / 音效 / 底部操作）
├── AppModel.swift               vivo GAIA 会话 + 主设备聚合 + 偏好与路由
├── LoginItem.swift              开机自启（SMAppService）
├── Kit/                        vivo GAIA 协议、解析、BLE GATT 传输
├── Bluetooth/
│   ├── BluetoothDevice.swift   设备模型、分类、电量解析
│   ├── PairedDevicesReader.swift  system_profiler 读取
│   ├── BluetoothDevicesModel.swift  设备列表 / 电量 / 连接动作
│   ├── ListeningModeModel.swift     统一降噪控制
│   ├── ListeningMode*.swift         AirPods CoreAudio HAL
│   ├── Vendor/RedmiModelCatalog.swift  Xiaomi / Redmi 型号与 EQ 能力表
│   └── Vendor/                     HUAWEI / Redmi / OPPO / 漫步者厂商协议
└── Usage/
    ├── UsageStatsModel.swift        连接会话、失败记录、日历与聚合
    ├── UsageStatsView.swift         使用时长页面
    ├── BatteryHistoryModel.swift    电量采样、耗电估算与满电周期
    ├── BatteryStatsView.swift       电量页面
    ├── UsageCalendarView.swift      使用日历与热力图
    └── ConnectionHistoryView.swift  连接历史
```

## 致谢与许可

- 蓝牙设备列表、电量、AirPods 降噪与 HUAWEI / Redmi / OPPO 厂商协议移植自
  [Status Trio](https://github.com/lingyired/status-trio)（Apache-2.0，Copyright 2026 lingyired），
  见 `LICENSES/Apache-2.0.txt` 与 `NOTICE`。
- vivo GAIA 协议实现参考并移植自
  [VivoPods](https://github.com/RyuMako/vivopods-mac)，其上游为
  [TWS-Pods-PC](https://github.com/Zhaoyi-ya/TWS-Pods-PC) 与 HyperEars 的逆向工作。
- 漫步者 BLE 控制协议参考
  [SimpleEdifier](https://github.com/Twilight-Xin/SimpleEdifier)，其原理参考
  [mEDIFIER](https://github.com/wh201906/mEDIFIER)。本项目中的实现为重新编写的 Swift 版本。
- 小米 / Redmi 的 FD2D / RCSP 配置帧、EQ 预设与型号能力数据参考
  [MiBudsClient](https://github.com/CesurPolat/MiBudsClient)（GPL-3.0）。

本项目整体以 **GPL-3.0-only** 发布，见 [LICENSE](LICENSE)。
