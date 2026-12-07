import Foundation

/// 一个 EQ / 情景模式预设。
struct RedmiEqPreset: Identifiable, Equatable, Sendable {
    let id: UInt8
    let name: String
}

/// Xiaomi / Redmi 型号能力表，数据取自 MiBudsClient 内的 Xiaomi 设备目录。
/// 只保留本应用已实现的 EQ 预设与低延迟标记；型号名按系统蓝牙名匹配。
enum RedmiModelCatalog {
    struct Model: Equatable, Sendable {
        let name: String
        let eqPresetIDs: [UInt8]
        let supportsLatency: Bool
    }

    static let models: [Model] = [
        Model(name: "Xiaomi OpenWear Stereo Pro", eqPresetIDs: [21, 14, 15, 1, 6], supportsLatency: false),
        Model(name: "Xiaomi Buds 5 Pro Wi-Fi", eqPresetIDs: [14, 15, 13, 6, 1, 12], supportsLatency: false),
        Model(name: "Xiaomi OpenWear Stereo", eqPresetIDs: [0, 6, 1], supportsLatency: false),
        Model(name: "REDMI Headphones Neo", eqPresetIDs: [21, 5, 6, 1], supportsLatency: false),
        Model(name: "Redmi Buds 4 Active", eqPresetIDs: [], supportsLatency: true),
        Model(name: "Redmi Buds 6 Active", eqPresetIDs: [0, 6, 5, 1, 7], supportsLatency: false),
        Model(name: "REDMI Buds 8 Active", eqPresetIDs: [21, 5, 1, 6, 7], supportsLatency: false),
        Model(name: "Redmi Buds 6 Lite", eqPresetIDs: [0, 6, 5, 1], supportsLatency: false),
        Model(name: "Redmi Buds 6 Play", eqPresetIDs: [0, 6, 5, 1, 7], supportsLatency: true),
        Model(name: "REDMI Buds 8 Lite", eqPresetIDs: [21, 5, 1, 6, 7], supportsLatency: false),
        Model(name: "Xiaomi Buds 5 Pro", eqPresetIDs: [14, 15, 13, 6, 1, 12], supportsLatency: false),
        Model(name: "Redmi Buds 4 Pro", eqPresetIDs: [0, 6, 5, 1], supportsLatency: false),
        Model(name: "Redmi Buds 5 Pro", eqPresetIDs: [0, 6, 5, 1], supportsLatency: false),
        Model(name: "Redmi Buds 6 Pro", eqPresetIDs: [0, 5, 6, 1], supportsLatency: false),
        Model(name: "REDMI Buds 8 Pro", eqPresetIDs: [0, 5, 6, 1], supportsLatency: false),
        Model(name: "Xiaomi Buds 5", eqPresetIDs: [0, 1, 6, 13, 11], supportsLatency: false),
        Model(name: "Xiaomi Buds 6", eqPresetIDs: [21, 14, 15, 13, 1, 6], supportsLatency: false),
        Model(name: "Redmi Buds 5", eqPresetIDs: [0, 6, 5, 1], supportsLatency: false),
        Model(name: "Redmi Buds 6", eqPresetIDs: [0, 6, 5, 1], supportsLatency: false),
        Model(name: "REDMI Buds 8", eqPresetIDs: [21, 5, 1, 6, 7], supportsLatency: false),
    ]

    /// 目录里没有的 Redmi / Xiaomi 耳机回退到这组常见预设。
    static let fallbackPresetIDs: [UInt8] = [0, 1, 5, 6]

    static let presetNames: [UInt8: String] = [
        0: "默认",
        1: "人声",
        2: "摇滚",
        3: "古典",
        4: "流行",
        5: "低音",
        6: "高音",
        7: "音量",
        11: "古典",
        12: "发烧",
        13: "减弱低音",
        14: "哈曼",
        15: "哈曼大师",
        16: "标准",
        17: "户外",
        18: "水下",
        21: "平衡",
    ]

    static func normalized(_ name: String) -> String {
        name.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{3000}", with: " ")
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    static func model(matching deviceName: String?) -> Model? {
        guard let deviceName else { return nil }
        let key = normalized(deviceName)
        guard !key.isEmpty else { return nil }
        return models.first { normalized($0.name) == key }
            ?? models.first { key.contains(normalized($0.name)) }
    }

    static func presets(for deviceName: String?) -> [RedmiEqPreset] {
        let ids = model(matching: deviceName)?.eqPresetIDs ?? fallbackPresetIDs
        return ids.compactMap { id in
            guard let name = presetNames[id] else { return nil }
            return RedmiEqPreset(id: id, name: name)
        }
    }

    /// The config ids a status refresh asks for. Low latency is only probed on
    /// models whose catalog entry declares it, so other devices are never sent
    /// an id they may reject.
    static func statusReadList(for deviceName: String?) -> [UInt16] {
        var ids = RedmiConfig.statusReadList
        if model(matching: deviceName)?.supportsLatency == true {
            ids.append(RedmiConfig.latency)
        }
        return ids
    }

    /// Upper bound of the ANC depth slider. Newer Xiaomi buds expose a 0~19
    /// continuous depth gear (measured on Buds 5 Pro); older models use a short
    /// preset list and get a 0~5 slider.
    static func ancLevelMax(for deviceName: String?) -> Int {
        guard let deviceName else { return 5 }
        let key = normalized(deviceName)
        return key.contains("xiaomi buds 5 pro") ? 19 : 5
    }
}
