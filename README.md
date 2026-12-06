# BudsBridge

macOS 菜单栏上的蓝牙耳机控制台，支持 vivo / iQOO、AirPods、漫步者，以及 HUAWEI、Redmi / Xiaomi、OPPO / OnePlus / realme 等品牌的降噪控制。

应用常驻状态栏，右侧显示当前主设备的电量（如 `L100 R100` 或 `85%`）。点击图标弹出下拉面板：

- **降噪控制**：降噪 / 通透 / 关闭 / 自适应（按设备实际支持的模式显示）
  - vivo / iQOO：GAIA GATT 私有协议
  - AirPods：CoreAudio 的 `lstm` / `lsms` 私有属性
  - HUAWEI FreeBuds：厂商 SPP 协议
  - Redmi / Xiaomi：`FD2D` 厂商 SPP 协议
  - OPPO / OnePlus / realme：OPO v1 厂商 SPP 协议
  - 漫步者（EDIFIER，W820NB 双金标版等）：BLE GATT 私有协议，支持降噪三档、情景模式（经典 / 流行 / 古典 / 摇滚）与电量读取；切换降噪后 5 秒内按钮会禁用，避免频繁切换
- **漫步者情景模式**：经典 / 流行 / 古典 / 摇滚，随降噪控制一起显示在面板中
- **蓝牙设备列表**：列出所有已配对的音频设备，显示连接状态与电量（左 / 右 / 仓或单声道），可直接连接 / 断开；漫步者电量通过其 BLE 控制通道读取
- **主设备切换**：点击任意已连接设备，菜单栏与降噪控制跟随该设备；默认跟随系统当前音频输出
- **vivo 多连接**：查看并切换 / 断开 vivo 耳机的多连接设备
- 刷新、开机自启、协议调试台、退出

耳机未连接时图标仍保留（显示 `—`），蓝牙关闭或未授权时图标变为警告符号。

## 运行

用 Xcode 打开 `BudsBridge.xcodeproj`，选择 `BudsBridge` scheme 运行即可。

首次启动会请求蓝牙权限，允许后即可发现已配对的耳机。

- `LSUIElement = true`：纯状态栏应用，无 Dock 图标
- 已关闭 App Sandbox：CoreBluetooth、IOBluetooth 与 `system_profiler` 需要该权限
- 调试日志：设置环境变量 `BUDSBRIDGE_VERBOSE=1` 后从终端运行可执行文件，可看到 vivo GAIA 收发包及蓝牙设备列表
- 漫步者调试：`BUDSBRIDGE_EDIFIER_PROBE=1` 直接探测 BLE 控制通道（无需先连接音频），
  `BUDSBRIDGE_EDIFIER_CONNECT=1|0` 连接 / 断开漫步者耳机

## 结构

```
BudsBridge/
├── main.swift                  AppKit 入口（NSStatusItem）
├── StatusBarController.swift   状态栏图标 + 下拉面板
├── PanelView.swift             面板 UI（设备 / 降噪 / 多连接 / 底部操作）
├── AppModel.swift              vivo GAIA 会话 + 主设备聚合
├── DebugConsoleView.swift      原始帧调试台
├── LoginItem.swift             开机自启（SMAppService）
├── Kit/                        vivo GAIA 协议、解析、BLE GATT 传输
└── Bluetooth/
    ├── BluetoothDevice.swift   设备模型、分类、电量解析
    ├── PairedDevicesReader.swift  system_profiler 读取
    ├── BluetoothDevicesModel.swift  设备列表 / 电量 / 连接动作
    ├── ListeningModeModel.swift     统一降噪控制
    ├── ListeningMode*.swift         AirPods CoreAudio HAL
    └── Vendor/                     HUAWEI / Redmi / OPPO / 漫步者厂商协议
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

本项目整体以 **GPL-3.0-only** 发布，见 [LICENSE](LICENSE)。
