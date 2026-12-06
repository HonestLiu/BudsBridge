<p align="center">
  <img src="docs/images/icon.png" width="120" alt="BudsBridge 应用图标">
</p>

<h1 align="center">BudsBridge</h1>

<p align="center">
  <strong>把耳机控制搬进 macOS 菜单栏。</strong><br>
  电量、降噪、通透、EQ 与使用统计，一个原生 SwiftUI 应用就够了。
</p>

<p align="center">
  <a href="https://github.com/HonestLiu/BudsBridge/releases/latest">
    <img src="https://img.shields.io/github/v/release/HonestLiu/BudsBridge?label=release" alt="最新版本">
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/github/license/HonestLiu/BudsBridge" alt="许可证">
  </a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-black?logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-5.0-F05138?logo=swift&logoColor=white" alt="Swift 5">
  <a href="https://github.com/HonestLiu/BudsBridge/releases">
    <img src="https://img.shields.io/github/downloads/HonestLiu/BudsBridge/total" alt="下载量">
  </a>
</p>

<p align="center">
  <a href="#下载">下载</a> ·
  <a href="#功能">功能</a> ·
  <a href="#支持的耳机">支持的耳机</a> ·
  <a href="#从源码构建">从源码构建</a> ·
  <a href="#自动更新">自动更新</a>
</p>

![BudsBridge 主界面](docs/images/main-window.png)

## 简介

macOS 原生并不提供第三方耳机的降噪切换、EQ 调节或精确电量。想换个聆听模式，往往要打开手机 App；想看左右耳电量，只能靠系统给出的一个模糊百分比。

**BudsBridge** 把这些能力集中到了菜单栏：点一下状态栏图标，就能查看主设备电量、切换降噪 / 通透 / 关闭、调整情景模式，并在所有已配对耳机之间快速切换。它还提供完整的主窗口、使用统计和调试台。

- **原生实现**：SwiftUI + AppKit，无 Electron，无第三方 UI 框架。
- **多品牌支持**：vivo / iQOO、AirPods、HUAWEI、EDIFIER、小米 / Redmi、OPPO / OnePlus / realme。
- **本地优先**：统计数据只保存在本机，没有账号，也没有遥测。
- **自动更新**：基于 [Sparkle](https://sparkle-project.org)，从 GitHub Releases 获取经过签名校验的更新。

## 功能

### 状态栏面板

菜单栏右侧实时显示当前主设备的电量（如 `L100 R100` 或 `85%`）。未连接时显示 `—`；蓝牙关闭或未授权时变为警告图标。

点击图标展开面板：

- **主设备概览**：设备名、连接状态、左 / 右 / 仓电量
- **聆听模式**：降噪 / 通透 / 关闭 / 自适应（按设备实际支持的模式显示）
- **情景模式（EQ）**：漫步者经典 / 流行 / 古典 / 摇滚；小米 / Redmi 按型号提供预设
- **蓝牙设备列表**：全部已配对音频设备，可直接连接 / 断开 / 切换主设备
- **底部操作**：主界面、使用统计、设置、刷新、退出

### 主窗口

默认 1100 × 760（最小 900 × 620），使用原生 `NavigationSplitView` 三栏结构：

- **侧栏**：我的设备 + 功能导航（概览 / 使用统计 / 调试台）
- **设备详情**：左右 / 仓电量环形表盘、聆听模式、音效、vivo 多连接设备管理、设备信息（MAC 可复制）、本次连接与今日 / 本周摘要
- **使用统计**：趋势图、设备对比、电量统计、使用日历、连接历史
- **设置**：通用、外观、统计、关于与更新

界面遵循 macOS 26 的 Liquid Glass 语言：macOS 26 及以上自动使用系统玻璃效果，更旧的系统回退到材质与细描边。

### 使用统计

提供四个范围（今日 / 本周 / 本月 / 年度）和四个子页面：

- **使用时长**：累计时长、最近 7 天趋势、设备对比、连续使用天数、最长单次 / 单日记录
- **电量统计**：电量变化曲线、单小时耗电估算、剩余可用时间、满电到低电量的完整周期
- **使用日历**：每日佩戴时长热力图
- **连接历史**：每次连接 / 断开的时间与持续时长、失败记录、断连次数、设备切换记录

统计口径：

- 使用时长 = 耳机与 Mac 保持连接的时间；应用退出时结束当前会话
- 电量只在耳机连接期间采样：变化时立即记录，长时间不变时每 15 分钟补一个心跳点
- 应用未运行时不会统计，建议在设置中开启「登录时启动」

### 设置

- **通用**：Dock 图标、启动时显示主窗口、登录时启动、关闭窗口后保持菜单栏运行、开发者模式
- **外观**：跟随系统 / 浅色 / 深色；菜单栏仅显示耳机图标；紧凑设备名
- **统计**：自动记录、保存历史、清除数据
- **更新**：自动检查更新、手动检查、打开项目主页

### 调试台

在设置中开启开发者模式后，可从侧栏进入调试台：收发帧过滤、搜索、自动滚动、复制与原始帧发送。适合排查厂商协议。

## 截图

### 状态栏面板

| vivo / iQOO | 小米 / Redmi | 漫步者 |
| :---: | :---: | :---: |
| <img src="docs/images/panel-vivo.jpg" width="260" alt="vivo 面板"> | <img src="docs/images/panel-redmi.jpg" width="260" alt="Redmi 面板"> | <img src="docs/images/panel-edifier.jpg" width="260" alt="漫步者面板"> |

### 使用统计

![使用统计](docs/images/statistics.png)

## 支持的耳机

| 品牌 / 系列 | 控制通道 | 主要能力 |
| --- | --- | --- |
| vivo / iQOO TWS | GAIA over BLE GATT | 降噪 / 通透 / 关闭 / 自适应、电量、多设备管理 |
| Apple AirPods | CoreAudio 私有属性（`lstm` / `lsms`） | 聆听模式 |
| HUAWEI FreeBuds | 厂商 SPP | 聆听模式 |
| EDIFIER 漫步者 | BLE GATT 私有协议 | 降噪三档、情景模式、电量 |
| 小米 / Redmi Buds | FD2D / RCSP SPP | 降噪三档、EQ 预设、左右 / 仓电量 |
| OPPO / OnePlus / realme | OPO v1 SPP | 聆听模式 |
| 其他已配对音频设备 | 系统蓝牙 | 设备列表、连接状态与系统电量 |

> 具体能力取决于耳机型号与固件版本。未列出的型号仍可通过系统蓝牙显示电量与连接状态；部分功能（如 Redmi 的低延迟模式与触控手势）尚未接入。

## 下载

前往 [Releases](https://github.com/HonestLiu/BudsBridge/releases/latest) 下载最新版本：

- `BudsBridge-x.y.z-macOS.dmg` — 推荐，拖入「应用程序」即可
- `BudsBridge-x.y.z-macOS.zip` — 解压后把 App 拖入「应用程序」

**系统要求**：macOS 14.0 或更高；Universal 二进制，支持 Apple Silicon 与 Intel。

### 首次启动

1. 打开 DMG，把 BudsBridge 拖入「应用程序」。
2. 若系统提示「无法验证开发者」或「Apple 无法检查其是否包含恶意软件」，请右键点击 App → **打开**，或在「系统设置 → 隐私与安全性」中点击**仍要打开**。
3. 首次启动会请求蓝牙权限，允许后才能发现耳机。
4. BudsBridge 默认只显示在菜单栏，不会出现在 Dock；可在设置中开启「在 Dock 中显示图标」。

> 应用当前使用 ad-hoc 签名，未经过 Apple 公证，因此首次手动安装需要上述确认。之后的自动更新不会再出现该提示。

## 自动更新

BudsBridge 使用 [Sparkle 2](https://sparkle-project.org) 检查 GitHub Releases：

- 默认每天自动检查一次，可在「设置 → 关于」中关闭或手动检查
- 更新包使用 EdDSA 签名，下载后由 Sparkle 校验再安装
- 更新源：`https://github.com/HonestLiu/BudsBridge/releases/latest/download/appcast.xml`

> 1.0.2 及更早的版本没有内置更新器，需要手动安装一次带更新功能的新版本；此后即可自动升级。

## 数据与隐私

- 没有账号系统，没有统计上报，唯一的外部请求是检查更新。
- 统计数据仅保存在本机 `~/Library/Application Support/BudsBridge/`：
  - `usage.json` — 连接会话与使用时长
  - `battery-history.json` — 电量采样
  - `connection-failures.json` — 连接失败记录
- 设置保存在 `UserDefaults`，可通过「设置 → 统计 → 清除统计数据」删除历史。

## 从源码构建

**环境要求**：macOS 14.0+、Xcode 27.2+（工程使用新版 `.xcproj` 格式）。

```bash
git clone https://github.com/HonestLiu/BudsBridge.git
cd BudsBridge
open BudsBridge.xcodeproj
```

在 Xcode 中选择 `BudsBridge` scheme 直接运行即可。Sparkle 通过 Swift Package Manager 自动解析，无需额外配置。

命令行构建：

```bash
xcodebuild \
  -project BudsBridge.xcodeproj \
  -scheme BudsBridge \
  -configuration Release \
  build
```

> 请保留代码签名（即使只是 ad-hoc）。macOS 的蓝牙权限按代码签名身份记录；完全关闭签名会导致 CoreBluetooth 始终返回未授权。

### 调试

设置环境变量后从终端启动可执行文件，可获得更详细的日志：

| 环境变量 | 作用 |
| --- | --- |
| `BUDSBRIDGE_VERBOSE=1` | 输出 GAIA 收发帧与蓝牙设备列表 |
| `BUDSBRIDGE_SHOW_MAIN_WINDOW=1` | 启动后自动打开主窗口 |
| `BUDSBRIDGE_SHOW_PANEL=1` | 启动后自动弹出状态栏面板 |
| `BUDSBRIDGE_ROUTE=overview\|statistics\|settings\|debug` | 指定主窗口初始页面 |
| `BUDSBRIDGE_SHOW_USAGE=1` | 打开使用统计页 |
| `BUDSBRIDGE_STATS_TAB=usage\|battery\|calendar\|connections` | 指定统计子页面 |
| `BUDSBRIDGE_EDIFIER_PROBE=1` | 直接探测漫步者 BLE 控制通道 |
| `BUDSBRIDGE_EDIFIER_CONNECT=1\|0` | 连接 / 断开漫步者耳机 |
| `BUDSBRIDGE_REDMI_CONNECT=1\|0` | 连接 / 断开小米 / Redmi 耳机 |
| `BUDSBRIDGE_REDMI_PROBE=1` | 读取 Redmi 降噪 / EQ / 电量 |
| `BUDSBRIDGE_REDMI_EQ=<预设 ID>` | 切换 Redmi EQ |

## 项目结构

```
BudsBridge/
├── BudsBridgeApp.swift       SwiftUI App 入口 + AppDelegate（NSStatusItem）
├── StatusBarController.swift 状态栏图标 + 下拉面板 + 主窗口
├── MainShellView.swift       主窗口：侧栏 / 详情路由 / 工具栏
├── DesignSystem.swift        Liquid Glass 兼容层、玻璃卡片与分段控件
├── DeviceDetailPage.swift    设备详情页（电量环 / 聆听模式 / 音效 / 多连接）
├── StatisticsPageView.swift  统计页（四个子页面 + 趋势图与设备对比）
├── SettingsPageView.swift    设置页（通用 / 外观 / 统计 / 关于与更新）
├── DebugPageView.swift       调试台（开发者模式）
├── PanelView.swift           状态栏下拉面板
├── AppModel.swift            vivo GAIA 会话 + 主设备聚合 + 偏好与路由
├── UpdaterModel.swift        Sparkle 自动更新
├── LoginItem.swift           开机自启（SMAppService）
├── Info.plist                Sparkle 更新源与公钥
├── Kit/                      vivo GAIA 协议、解析、BLE GATT 传输
├── Bluetooth/
│   ├── BluetoothDevice.swift      设备模型、分类、电量解析
│   ├── PairedDevicesReader.swift  系统已配对设备读取
│   ├── BluetoothDevicesModel.swift 设备列表 / 电量 / 连接动作
│   ├── ListeningModeModel.swift   统一降噪控制
│   ├── ListeningMode*.swift        AirPods CoreAudio HAL
│   └── Vendor/                    HUAWEI / Redmi / OPPO / 漫步者厂商协议
└── Usage/
    ├── UsageStatsModel.swift      连接会话、失败记录、日历与聚合
    ├── UsageStatsView.swift       使用时长页面
    ├── BatteryHistoryModel.swift  电量采样与耗电估算
    ├── BatteryStatsView.swift     电量页面
    ├── UsageCalendarView.swift    使用日历与热力图
    └── ConnectionHistoryView.swift 连接历史
```

发布流程见 [`.github/workflows/release.yml`](.github/workflows/release.yml)：构建 Universal 二进制、打包 DMG / ZIP、生成并签名 Sparkle appcast，然后发布到 GitHub Release。

## 贡献

欢迎提交 Issue 和 Pull Request，尤其是：

- 新耳机型号的协议支持与能力表
- 厂商协议抓包与逆向资料
- 界面细节、本地化与文档改进

提交 PR 前请尽量在真实设备上验证，并在说明中写明耳机型号、固件版本与 macOS 版本。涉及蓝牙协议的问题，附上调试台日志会非常有帮助。

## 致谢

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
- 自动更新由 [Sparkle](https://sparkle-project.org) 提供。

## 许可证

本项目整体以 **GPL-3.0-only** 发布，见 [LICENSE](LICENSE)。第三方组件与协议实现的许可证见 `LICENSES/` 与 [NOTICE](NOTICE)。

## 免责声明

BudsBridge 是第三方开源项目，与 vivo、Apple、HUAWEI、EDIFIER、小米、OPPO 等品牌没有关联，也未获得其官方授权。项目中的厂商协议来自社区逆向与公开资料，可能随固件更新失效。使用本软件的风险由使用者自行承担。
