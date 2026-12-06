import Foundation

/// Edifier's noise-control modes, as SimpleEdifier documents them.
///
/// The raw values are the `C1` write payload's second byte and the `CC` state
/// response's mode byte.
enum EdifierNoiseMode: UInt8, Equatable, Sendable {
    /// 标准模式（关闭降噪）
    case normal = 1
    /// 降噪模式
    case reduction = 2
    /// 环境声模式
    case ambient = 3
}

/// One reading of an Edifier headset's noise-control state.
struct EdifierNoiseState: Equatable, Sendable {
    let mode: EdifierNoiseMode

    /// The mode the shared listening-mode control labels this state with.
    var listeningMode: BluetoothListeningMode {
        switch mode {
        case .normal: return .off
        case .reduction: return .noiseCancellation
        case .ambient: return .transparency
        }
    }

    /// Edifier's three modes match the hardware's own cycle, so `off` is a drawn
    /// capsule just like it is for HUAWEI / Redmi / OPPO.
    static let selectableListeningModes: [BluetoothListeningMode] = [
        .noiseCancellation, .transparency, .off
    ]

    /// Maps a tapped capsule to the `C1` command's mode byte.
    static func noiseMode(for listeningMode: BluetoothListeningMode) -> EdifierNoiseMode? {
        switch listeningMode {
        case .off: return .normal
        case .noiseCancellation: return .reduction
        case .transparency: return .ambient
        case .adaptive: return nil
        }
    }
}

/// Edifier's EQ / scenario presets.
///
/// The raw values are the `C4` write payload's second byte and the `95` state
/// response's preset byte, exactly as SimpleEdifier numbers them.
enum EdifierEqMode: UInt8, CaseIterable, Identifiable, Equatable, Sendable {
    case normal = 0
    case pop = 1
    case classical = 2
    case rock = 3

    var id: UInt8 { rawValue }

    var displayName: String {
        switch self {
        case .normal: return "经典"
        case .pop: return "流行"
        case .classical: return "古典"
        case .rock: return "摇滚"
        }
    }
}

/// The commands SimpleEdifier uses for the features this app drives.
enum EdifierCommand {
    /// 读取当前降噪模式与音量。响应 `BB 03 CC mode volume crc`.
    static let readState: [UInt8] = [0xCC]
    /// 读取电量。响应 `BB 02 D0 percent crc`.
    static let readBattery: [UInt8] = [0xD0]
    /// 读取当前 EQ / 情景模式。实测 W820NB 回包为 `BB 02 D5 preset crc`；
    /// 部分机型 / 参考实现使用 `95`，回读时两种都接受。
    static let readEq: [UInt8] = [0xD5]

    /// 设置降噪模式：`C1 01` 标准、`C1 02` 降噪、`C1 03` 环境声。
    static func setNoise(_ mode: EdifierNoiseMode) -> [UInt8] {
        [0xC1, mode.rawValue]
    }

    /// 设置 EQ / 情景模式：`C4 00` 经典、`C4 01` 流行、`C4 02` 古典、`C4 03` 摇滚。
    static func setEq(_ mode: EdifierEqMode) -> [UInt8] {
        [0xC4, mode.rawValue]
    }
}

/// Edifier's BLE frame format.
///
/// Outgoing (`SimpleEdifier.ConnectDevice.makeFullCmd`):
///
///     AA | length(1) | command/payload | CRC16(2, big-endian)
///
/// Incoming notifications:
///
///     BB | length(1) | command/payload | CRC16(2, big-endian)
///
/// `length` counts the bytes after the length field and excludes the two CRC
/// bytes. The checksum is `0x2019 + sum(all bytes before CRC)`, truncated to
/// 16 bits.
enum EdifierFrame {
    static let writeMagic: UInt8 = 0xAA
    static let readMagic: UInt8 = 0xBB
    static let crcSeed: UInt32 = 0x2019

    /// Encodes one outgoing command.
    static func encode(_ payload: [UInt8]) -> [UInt8] {
        var out = [writeMagic, UInt8(truncatingIfNeeded: payload.count)]
        out.append(contentsOf: payload)
        let crc = checksum(out)
        out.append(UInt8(truncatingIfNeeded: crc >> 8))
        out.append(UInt8(truncatingIfNeeded: crc))
        return out
    }

    /// Decodes one incoming notification. Returns `nil` for a partial, malformed
    /// or checksum-mismatched frame so the caller can drop it.
    static func decode(_ bytes: [UInt8]) -> (command: UInt8, payload: [UInt8])? {
        guard bytes.count >= 4, bytes[0] == readMagic else { return nil }
        let length = Int(bytes[1])
        let total = length + 4
        guard bytes.count == total else { return nil }

        let crc = UInt16(bytes[total - 2]) << 8 | UInt16(bytes[total - 1])
        guard checksum(Array(bytes[0..<(total - 2)])) == crc else { return nil }

        let body = Array(bytes[2..<(2 + length)])
        guard let command = body.first else { return nil }
        return (command, Array(body.dropFirst()))
    }

    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum = crcSeed
        for byte in bytes { sum &+= UInt32(byte) }
        return UInt16(truncatingIfNeeded: sum)
    }
}

/// One snapshot of an Edifier headset: its noise mode, EQ preset and, when
/// readable, battery percentage.
struct EdifierSnapshot: Sendable, Equatable {
    let state: EdifierNoiseState
    let battery: Int?
    var eq: EdifierEqMode? = nil
}

/// Why an Edifier BLE operation could not complete.
enum EdifierError: Error, Equatable, Sendable {
    case bluetoothUnavailable
    case deviceNotFound
    case connectionFailed
    case serviceNotFound
    case channelUnavailable
    case timeout
    case malformedResponse
}
