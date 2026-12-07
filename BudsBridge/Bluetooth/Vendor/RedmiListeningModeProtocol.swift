import Foundation

/// The three noise-control modes a Redmi / Xiaomi earbuds-family device exposes
/// over its vendor SPP channel.
///
/// The raw values are the third byte of the `08` write payload and the mode byte
/// that the state TLVs report. `off` is the mode the UI calls “关闭”, `cancellation`
/// is “降噪”, and `transparency` is “通透”.
///
/// Adapted from Apechi/XiaomayEarbudsWin (MIT) and the Redmi Buds for Mac
/// reference implementation.
enum RedmiNoiseMode: UInt8, CaseIterable, Equatable, Sendable {
    case off = 0
    case cancellation = 1
    case transparency = 2

    var title: String {
        switch self {
        case .off: return "关闭"
        case .cancellation: return "降噪"
        case .transparency: return "通透"
        }
    }
}

extension RedmiNoiseMode {
    /// The `08` write payload for this mode.
    ///
    /// The reference implementation always sends `[2, 4, mode]`; `2 4` select the
    /// noise-control parameter slot, and the trailing byte is the mode value.
    var writePayload: [UInt8] { [2, 4, rawValue] }

    /// The shared listening-mode this state maps to.
    var listeningMode: BluetoothListeningMode {
        switch self {
        case .off: return .off
        case .cancellation: return .noiseCancellation
        case .transparency: return .transparency
        }
    }
}

/// Maps a shared listening mode to a Redmi mode, or `nil` for a mode this
/// protocol cannot express (`.adaptive`).
func redmiMode(for listeningMode: BluetoothListeningMode) -> RedmiNoiseMode? {
    switch listeningMode {
    case .off: return .off
    case .noiseCancellation: return .cancellation
    case .transparency: return .transparency
    case .adaptive: return nil
    }
}

/// RCSP configuration IDs used by the Mi / Redmi feature set.
enum RedmiConfig {
    /// 手势：[类型, 左, 右] 三元组拼接；写入时不改的一侧填 0xFF。
    static let gestures: UInt16 = 0x0002
    /// 自动接听。
    static let autoAnswer: UInt16 = 0x0003
    /// 双设备连接。
    static let dualDevice: UInt16 = 0x0004
    /// EQ / 情景模式预设。读取响应值为 1 字节预设 ID。
    static let eqProfile: UInt16 = 0x0007
    /// 查找耳机：[state, which]；state 1=响铃 0=停止，which 1=左 2=右 3=双耳。
    static let findDevice: UInt16 = 0x0009
    /// 长按循环的降噪模式集合。位图：bit2 通透、bit1 降噪、bit0 关闭。
    static let ancCycle: UInt16 = 0x000A
    /// 降噪 / 通透 模式+强度：[模式, 档位]。
    static let noiseLevel: UInt16 = 0x000B
    /// 佩戴 / 入盒状态（只读）。位图：bit3 左佩戴、bit2 右佩戴、bit1 左在盒、bit0 右在盒。
    static let wearInCase: UInt16 = 0x000C
    /// 智能免摘：[开关, 恢复秒数]，秒数 0/5/10/15/255。
    static let smartPause: UInt16 = 0x000D
    /// 空间音频开关（写）。位图，见 `RedmiSpatialAudio`。
    static let spatialWrite: UInt16 = 0x001D
    /// 空间音频状态（读）。
    static let spatialRead: UInt16 = 0x001E
    /// 自适应降噪。
    static let adaptiveAnc: UInt16 = 0x0025
    /// 自适应听感（按耳道与佩戴调音）。
    static let adaptiveSense: UInt16 = 0x0029
    /// 低延迟 / 游戏模式。
    static let latency: UInt16 = 0x002F
    /// 场景渲染：关 [0]；开 [1, 场景]。
    static let scene: UInt16 = 0x0036
    /// 空间音频提示音。
    static let spatialNotify: UInt16 = 0x003A
    /// 个性化降噪。
    static let personalizedAnc: UInt16 = 0x003B
    /// 自适应音量。
    static let adaptiveVolume: UInt16 = 0x0048

    /// 状态页批量读取的配置项，顺序与小米耳机 App 一致。
    static let statusReadList: [UInt16] = [
        0x0002, 0x0003, 0x0004, 0x0007, 0x000A, 0x000B, 0x000C, 0x000D,
        0x001E, 0x0025, 0x0029, 0x0036, 0x003A, 0x003B, 0x0048,
    ]

    /// opcode 0x08 的 Vendor TLV 类型。
    enum VendorType: UInt8 {
        case hotword = 0x02
        case noiseMode = 0x04
        case wearDetect = 0x06
    }
}

/// 通透档位（0x0B 的模式 2）。0~3 为通用档位；个别型号的档位表由云端下发。
let redmiTransparencyLevels: [(value: UInt8, name: String)] = [
    (0, "标准"), (1, "人声增强"), (2, "环境增强"), (3, "人声增强+"),
]

/// 场景渲染（0x36）。
let redmiSceneOptions: [(value: UInt8, name: String)] = [
    (1, "标准"), (2, "音乐"), (3, "视频"), (4, "游戏"), (5, "听书"),
]

/// 手势类型（0x02 三元组的第一个字节）。
enum RedmiGestureType: UInt8, CaseIterable, Identifiable, Sendable {
    case doubleTap = 1
    case tripleTap = 2
    case longPress = 3
    case singleTap = 4
    case swipe = 5

    var id: UInt8 { rawValue }

    var name: String {
        switch self {
        case .doubleTap: return "双击"
        case .tripleTap: return "三击"
        case .longPress: return "长按"
        case .singleTap: return "单击"
        case .swipe: return "滑动"
        }
    }
}

/// 手势动作（0x02 三元组的左右两字节）。
enum RedmiGestureAction: UInt8, CaseIterable, Identifiable, Sendable {
    case xiaoai = 0
    case playPause = 1
    case previous = 2
    case next = 3
    case volumeUp = 4
    case volumeDown = 5
    case cycleNoiseMode = 6
    case gameMode = 7
    case none = 8
    case photo = 9
    case record = 10
    case volume = 11
    case translate = 12

    var id: UInt8 { rawValue }

    var name: String {
        switch self {
        case .xiaoai: return "小爱同学"
        case .playPause: return "播放/暂停"
        case .previous: return "上一首"
        case .next: return "下一首"
        case .volumeUp: return "音量+"
        case .volumeDown: return "音量-"
        case .cycleNoiseMode: return "切换降噪模式"
        case .gameMode: return "游戏模式"
        case .none: return "无"
        case .photo: return "拍照"
        case .record: return "录音"
        case .volume: return "调节音量"
        case .translate: return "同传翻译"
        }
    }
}

/// 智能免摘的恢复时长（0x0D）。
enum RedmiSmartPause: UInt8, CaseIterable, Identifiable, Sendable {
    case off = 0
    case seconds5 = 5
    case seconds10 = 10
    case seconds15 = 15
    case always = 255

    var id: UInt8 { rawValue }

    var name: String {
        switch self {
        case .off: return "关闭"
        case .seconds5: return "5 秒后恢复"
        case .seconds10: return "10 秒后恢复"
        case .seconds15: return "15 秒后恢复"
        case .always: return "不自动恢复"
        }
    }
}

/// 空间音频状态位（读 0x1E / 写 0x1D）。
enum RedmiSpatialAudio {
    static let enabled: UInt8 = 0x01
    static let preferenceMask: UInt8 = 0x06
    static let headTracking: UInt8 = 0x08
    static let virtualSurround: UInt8 = 0x10

    static func prefersLowLatency(_ bits: UInt8) -> Bool {
        (bits & preferenceMask) >> 1 == 1
    }
}

/// 一条生效中的手势设置。
struct RedmiGestureAssignment: Identifiable, Equatable, Sendable {
    let type: UInt8
    var left: UInt8
    var right: UInt8

    var id: UInt8 { type }

    var name: String {
        RedmiGestureType(rawValue: type)?.name ?? "手势 \(type)"
    }

    var leftActionName: String {
        RedmiGestureAction(rawValue: left)?.name ?? "\(left)"
    }

    var rightActionName: String {
        RedmiGestureAction(rawValue: right)?.name ?? "\(right)"
    }
}

/// 一次运行状态的快照，来自认证后耳机推送与读回。
struct RedmiRuntimeState: Equatable, Sendable {
    var mode: RedmiNoiseMode?
    var wearDetect: Bool?
    var hotword: Bool?
    var firmware: String?
    var configs: [UInt16: [UInt8]] = [:]
}

/// One snapshot of a Xiaomi / Redmi device over the FD2D control channel.
struct RedmiSnapshot: Equatable, Sendable {
    var mode: RedmiNoiseMode
    /// Current EQ preset ID, when the device answered the config read.
    var eqProfile: UInt8?
    var left: Int?
    var right: Int?
    var caseBattery: Int?
    /// 设备回过的全部配置项；某个功能只在对应 id 存在时才展示。
    var configs: [UInt16: [UInt8]] = [:]
    var wearDetect: Bool?
    var hotword: Bool?
    var firmware: String?

    func value(_ id: UInt16) -> [UInt8]? { configs[id] }

    func flag(_ id: UInt16) -> Bool { configs[id]?.first == 1 }

    /// 降噪强度：0x0B 的第一字节为 1（降噪）时的档位。
    var ancLevel: UInt8? {
        guard let value = configs[RedmiConfig.noiseLevel], value.count >= 2, value[0] == 1 else {
            return nil
        }
        return value[1]
    }

    /// 通透档位：0x0B 的第一字节为 2（通透）时的档位。
    var transparencyLevel: UInt8? {
        guard let value = configs[RedmiConfig.noiseLevel], value.count >= 2, value[0] == 2 else {
            return nil
        }
        return value[1]
    }

    var adaptiveAnc: Bool { flag(RedmiConfig.adaptiveAnc) }
    var personalizedAnc: Bool { flag(RedmiConfig.personalizedAnc) }
    var adaptiveSense: Bool { flag(RedmiConfig.adaptiveSense) }
    var adaptiveVolume: Bool { flag(RedmiConfig.adaptiveVolume) }
    var autoAnswer: Bool { flag(RedmiConfig.autoAnswer) }
    var dualDevice: Bool { flag(RedmiConfig.dualDevice) }
    var latency: Bool { flag(RedmiConfig.latency) }
    var spatialBits: UInt8? { configs[RedmiConfig.spatialRead]?.first }
    var spatialEnabled: Bool { (spatialBits ?? 0) & RedmiSpatialAudio.enabled != 0 }
    var headTracking: Bool { (spatialBits ?? 0) & RedmiSpatialAudio.headTracking != 0 }
    var spatialPrefersLowLatency: Bool { RedmiSpatialAudio.prefersLowLatency(spatialBits ?? 0) }

    /// 场景渲染的当前场景；0 表示关闭。
    var scene: UInt8 {
        guard let value = configs[RedmiConfig.scene], value.first == 1, value.count >= 2 else {
            return 0
        }
        return value[1]
    }

    /// 智能免摘的恢复时长；0 表示关闭。
    var smartPause: UInt8 {
        guard let value = configs[RedmiConfig.smartPause], value.first == 1, value.count >= 2 else {
            return 0
        }
        return value[1]
    }

    /// 0x02 配置解析出的手势表。
    var gestures: [RedmiGestureAssignment] {
        guard let value = configs[RedmiConfig.gestures] else { return [] }
        var assignments: [RedmiGestureAssignment] = []
        var index = 0
        while index + 2 < value.count {
            let type = value[index]
            if type != 0 {
                assignments.append(RedmiGestureAssignment(
                    type: type,
                    left: value[index + 1],
                    right: value[index + 2]
                ))
            }
            index += 3
        }
        return assignments
    }
}

/// Parses RCSP length-prefixed config records:
///
///     [length:1] [config:2] [value:length-2]
///
/// `length` includes the two config bytes but not the length byte itself.
enum RedmiConfigRecords {
    static func parse(_ bytes: [UInt8]) -> [UInt16: [UInt8]]? {
        var records: [UInt16: [UInt8]] = [:]
        var position = 0
        while position < bytes.count {
            guard position + 3 <= bytes.count else { return nil }
            let length = Int(bytes[position])
            let config = UInt16(bytes[position + 1]) << 8 | UInt16(bytes[position + 2])
            let end: Int
            if length == 255 {
                // Extended record (FF / 0034) carries a big-endian value length.
                guard config == 0x0034, position + 5 <= bytes.count else { return nil }
                let extended = Int(bytes[position + 3]) << 8 | Int(bytes[position + 4])
                end = position + 5 + extended
            } else {
                end = position + 1 + length
            }
            guard length >= 2, end <= bytes.count, records[config] == nil else { return nil }
            records[config] = Array(bytes[(position + 3)..<end])
            position = end
        }
        return records
    }
}

/// One vendor SPP frame as sent to / received from a Redmi earbuds device.
///
/// Wire format (big-endian length, status only in non-request frames):
///
///    FE DC BA | type(1) | opcode(1) | len(2) | [status(1)] | seq(1) | payload | EF
///
/// `len` covers `payload.count + (isRequest ? 1 : 2)` — i.e. the sequence byte
/// plus the status byte when present. A request has the `0x40` bit set in its
/// type and omits the status byte; a response clears that bit and carries it.
struct RedmiBudsFrame: Equatable, Sendable {
    var type: UInt8 = 0xC4
    var opcode: UInt8
    var sequence: UInt8
    var payload: [UInt8] = []
    var status: UInt8 = 0

    var isRequest: Bool { type & 0x40 != 0 }

    var bytes: [UInt8] {
        let count = payload.count + (isRequest ? 1 : 2)
        return [0xFE, 0xDC, 0xBA, type, opcode, UInt8(count >> 8), UInt8(count & 255)]
            + (isRequest ? [] : [status]) + [sequence] + payload + [0xEF]
    }
}

/// Decodes a byte stream into `RedmiBudsFrame`s.
///
/// RFCOMM is a stream: a frame may arrive fragmented or be coalesced with the
/// next, and a frame header can appear inside another frame's payload. The
/// decoder scans for the `FE DC BA` sync header, validates length and terminator,
/// and only emits a frame once its whole payload is buffered.
struct RedmiBudsFrameDecoder: Sendable {
    private var buffer: [UInt8] = []

    init() {}

    /// Appends bytes and returns any complete frames decoded so far. Incomplete
    /// frames stay buffered for the next call.
    mutating func append(_ bytes: [UInt8]) -> [RedmiBudsFrame] {
        buffer += bytes
        var frames: [RedmiBudsFrame] = []
        while buffer.count >= 3 {
            guard Array(buffer.prefix(3)) == [0xFE, 0xDC, 0xBA] else {
                buffer.removeFirst()
                continue
            }
            guard buffer.count >= 7 else { break }
            let isRequest = buffer[3] & 0x40 != 0
            let overhead = isRequest ? 1 : 2
            let length = Int(buffer[5]) << 8 | Int(buffer[6])
            guard length >= overhead, length <= 4096 else {
                buffer.removeFirst()
                continue
            }
            let total = 8 + length
            guard buffer.count >= total else { break }
            guard buffer[total - 1] == 0xEF else {
                buffer.removeFirst()
                continue
            }
            let offset = isRequest ? 8 : 9
            frames.append(RedmiBudsFrame(
                type: buffer[3],
                opcode: buffer[4],
                sequence: buffer[offset - 1],
                payload: Array(buffer[offset..<(total - 1)]),
                status: isRequest ? 0 : buffer[7]
            ))
            buffer.removeFirst(total)
        }
        return frames
    }
}

/// The decoded state a Redmi device reports: current noise mode, config
/// records, run-info flags and per-ear / case battery percentages.
///
/// `revision` increments whenever a value actually changes, so the control
/// session can tell a real device push from a routine read-back and refresh
/// the UI only when something moved.
struct RedmiBudsState: Equatable, Sendable {
    var mode: RedmiNoiseMode?
    private(set) var modeRevision = 0
    var left: UInt8?
    var right: UInt8?
    var caseBattery: UInt8?
    var configs: [UInt16: [UInt8]] = [:]
    var wearDetect: Bool?
    var hotword: Bool?
    var firmware: String?
    private(set) var revision = 0

    mutating func update(from frame: RedmiBudsFrame) {
        guard frame.status == 0 else { return }
        switch frame.opcode {
        case 0xF3, 0xF4:
            mergeConfigs(frame.payload)
        case 0x02:
            parseTLVs(frame.payload) { index, item in
                if index == 0x07, item.count >= 3 { updateBattery(Array(item[0...2])) }
                if index == 0x01, item.count >= 2 {
                    let high = item[0], low = item[1]
                    let version = "\(high >> 4).\(high & 0xF).\(low >> 4).\(low & 0xF)"
                    if firmware != version {
                        firmware = version
                        revision += 1
                    }
                }
            }
        case 0x09:
            parseTLVs(frame.payload) { index, item in
                if index == 0x09, item.count >= 1 { recordMode(item[0]) }
                // 0x0A：0 = 佩戴检测开启，1 = 关闭。
                if index == 0x0A, item.count >= 1 {
                    let enabled = item[0] == 0
                    if wearDetect != enabled {
                        wearDetect = enabled
                        revision += 1
                    }
                }
                // 0x05 里嵌着格式同 0x08 的 [长度, 类型, 值]，类型 2 是语音热词。
                if index == 0x05, item.count >= 3, item[1] == RedmiConfig.VendorType.hotword.rawValue {
                    let enabled = item[2] == 1
                    if hotword != enabled {
                        hotword = enabled
                        revision += 1
                    }
                }
            }
        case 0x0E:
            parseTLVs(frame.payload) { index, item in
                if index == 0x00, item.count >= 3 { updateBattery(Array(item[0...2])) }
                if index == 0x04, item.count >= 1 { recordMode(item[0]) }
            }
        default:
            break
        }
    }

    /// 一帧里可能有多条 [len][idHi][idLo][value...]，全部并入配置表。
    private mutating func mergeConfigs(_ payload: [UInt8]) {
        guard let records = RedmiConfigRecords.parse(payload) else { return }
        for (config, value) in records {
            if configs[config] != value {
                configs[config] = value
                revision += 1
            }
            if config == RedmiConfig.noiseLevel, let mode = value.first {
                recordMode(mode)
            }
        }
    }

    private mutating func recordMode(_ value: UInt8) {
        guard let mode = RedmiNoiseMode(rawValue: value), self.mode != mode else { return }
        self.mode = mode
        modeRevision += 1
        revision += 1
    }

    private mutating func updateBattery(_ values: [UInt8]) {
        func percent(_ v: UInt8) -> UInt8? {
            v == 255 || v & 127 > 100 ? nil : v & 127
        }
        let left = percent(values[0])
        let right = percent(values[1])
        let caseBattery = percent(values[2])
        guard self.left != left || self.right != right || self.caseBattery != caseBattery else {
            return
        }
        self.left = left
        self.right = right
        self.caseBattery = caseBattery
        revision += 1
    }

    /// 负载是一串 TLV：[len][index][value...]，len 不含自身。
    /// 值以 0 基数组传入：切片会保留父数组下标，直接下表会读错或越界。
    private func parseTLVs(_ payload: [UInt8], _ body: (UInt8, [UInt8]) -> Void) {
        var i = 0
        while i + 1 < payload.count {
            let len = Int(payload[i])
            let end = min(i + 1 + len, payload.count)
            body(
                payload[i + 1],
                Array(payload[min(i + 2, end)..<end])
            )
            i += len + 1
        }
    }
}

/// The Redmi vendor-SPP protocol state machine.
///
/// Owns the sequence counter and walks the multi-step challenge handshake that
/// authenticates the control channel, then tracks mode writes and read-back.
/// Feed decoded frames to `receive`; it returns frames to send in reply.
struct RedmiBudsProtocol: Sendable {
    private var sequence: UInt8 = 0
    private var challengeSequence: UInt8?
    private var confirmSequence: UInt8?
    private(set) var authenticated = false
    private(set) var state = RedmiBudsState()

    mutating func request(_ opcode: UInt8, _ payload: [UInt8]) -> RedmiBudsFrame {
        defer { sequence &+= 1 }
        return RedmiBudsFrame(opcode: opcode, sequence: sequence, payload: payload)
    }

    /// The initial `50` authentication frame carrying a random challenge.
    mutating func begin() -> RedmiBudsFrame {
        let frame = request(0x50, [1] + (0..<16).map { _ in UInt8.random(in: 0...255) })
        challengeSequence = frame.sequence
        return frame
    }

    mutating func setMode(_ mode: RedmiNoiseMode) -> RedmiBudsFrame {
        request(0x08, [2, 4, mode.rawValue])
    }

    mutating func readMode() -> RedmiBudsFrame {
        request(0x09, [255, 255, 255, 255])
    }

    /// RCSP configuration read (`F3` + config id), used by EQ / latency.
    mutating func readConfig(_ config: UInt16) -> RedmiBudsFrame {
        readConfigs([config])
    }

    /// RCSP batch configuration read (`F3` + id pairs).
    mutating func readConfigs(_ configs: [UInt16]) -> RedmiBudsFrame {
        request(0xF3, configs.flatMap {
            [UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)]
        })
    }

    /// Device run info (`09`), carrying noise mode, wear detection and hotword.
    mutating func readRunInfo() -> RedmiBudsFrame {
        request(0x09, [255, 255, 255, 255])
    }

    /// Device info (`02`), carrying battery and firmware version.
    mutating func readDeviceInfo() -> RedmiBudsFrame {
        request(0x02, [255, 255, 255, 255])
    }

    /// Vendor TLV write (`08` `[len, type, value]`), used by wear detect and hotword.
    mutating func vendorSet(_ type: RedmiConfig.VendorType, _ value: UInt8) -> RedmiBudsFrame {
        request(0x08, [2, type.rawValue, value])
    }

    /// Start or stop the find-my-earbuds ring (`F2` 0x09 `[state, which]`).
    mutating func find(_ ringing: Bool) -> RedmiBudsFrame {
        writeConfig(RedmiConfig.findDevice, value: [ringing ? 1 : 0, 3])
    }

    /// RCSP configuration write (`F2`), payload `[length][config:2][value]`.
    mutating func writeConfig(_ config: UInt16, value: [UInt8]) -> RedmiBudsFrame {
        request(
            0xF2,
            [UInt8(truncatingIfNeeded: 2 + value.count),
             UInt8(truncatingIfNeeded: config >> 8),
             UInt8(truncatingIfNeeded: config)]
                + value
        )
    }

    /// Feeds one received frame and returns frames to send in response.
    mutating func receive(_ frame: RedmiBudsFrame) -> [RedmiBudsFrame] {
        func reply(_ payload: [UInt8] = []) -> RedmiBudsFrame {
            RedmiBudsFrame(type: 0x04, opcode: frame.opcode, sequence: frame.sequence, payload: payload)
        }
        if frame.opcode == 0x50 {
            if !authenticated, frame.type == 0x04, frame.status == 0,
               frame.sequence == challengeSequence, confirmSequence == nil {
                let confirm = request(0x51, [1, 0])
                confirmSequence = confirm.sequence
                return [confirm]
            }
            // Real Buds 8 also sends `C4` challenges after our confirmation has
            // completed, and they must be answered with an auth response.
            if frame.isRequest, frame.payload.count == 17, frame.payload.first == 1 {
                return [reply([1] + RedmiBudsAuthentication.response(to: Array(frame.payload.dropFirst())))]
            }
        }
        if frame.opcode == 0x51 {
            if frame.type == 0x04, frame.status == 0, frame.sequence == confirmSequence, !authenticated {
                authenticated = true
                return [reply([1]), request(0x02, [255, 255, 255, 255]), readMode()]
            }
            if frame.type == 0xC0 { return [reply([1])] }
        }
        guard authenticated else { return [] }
        // Never interpret incoming requests as read-back state.
        if [UInt8(0x04), 0xC0, 0xC7].contains(frame.type) { state.update(from: frame) }
        if frame.opcode == 0x0E || frame.opcode == 0xF4 { return [reply()] }
        return []
    }
}

/// The Redmi / Xiaomi earbuds challenge-response authentication, ported from
/// Apechi/XiaomayEarbudsWin `bt/auth.rs` (MIT).
enum RedmiBudsAuthentication {
    static let plaintext: [UInt8] =
        [0x11, 0x22, 0x33, 0x33, 0x22, 0x11, 0x11, 0x22, 0x33, 0x33, 0x22, 0x11, 0x11, 0x22, 0x33, 0x33]
    static let coefficients = [
        [2, 1, 1, 1, 4, 2, 1, 1, 2, 2, 4, 2, 4, 4, 16, 8],
        [2, 1, 1, 1, 4, 2, 1, 1, 1, 1, 2, 1, 2, 2, 8, 4],
        [1, 1, 4, 2, 2, 2, 4, 2, 16, 8, 4, 4, 2, 1, 1, 1],
        [1, 1, 4, 2, 1, 1, 2, 1, 8, 4, 2, 2, 2, 1, 1, 1],
        [16, 8, 2, 2, 4, 2, 4, 4, 1, 1, 4, 2, 1, 1, 2, 1],
        [8, 4, 1, 1, 2, 1, 2, 2, 1, 1, 4, 2, 1, 1, 2, 1],
        [2, 2, 4, 2, 4, 4, 16, 8, 2, 1, 1, 1, 4, 2, 1, 1],
        [1, 1, 2, 1, 2, 2, 8, 4, 2, 1, 1, 1, 4, 2, 1, 1],
        [4, 2, 4, 4, 16, 8, 2, 2, 1, 1, 2, 1, 1, 1, 4, 2],
        [2, 1, 2, 2, 8, 4, 1, 1, 1, 1, 2, 1, 1, 1, 4, 2],
        [4, 4, 16, 8, 1, 1, 2, 1, 4, 2, 1, 1, 4, 2, 2, 2],
        [2, 2, 8, 4, 1, 1, 2, 1, 4, 2, 1, 1, 2, 1, 1, 1],
        [1, 1, 2, 1, 1, 1, 4, 2, 4, 4, 16, 8, 2, 2, 4, 2],
        [1, 1, 2, 1, 1, 1, 4, 2, 2, 2, 8, 4, 1, 1, 2, 1],
        [4, 2, 1, 1, 2, 1, 1, 1, 4, 2, 2, 2, 16, 8, 4, 4],
        [4, 2, 1, 1, 2, 1, 1, 1, 2, 1, 1, 1, 8, 4, 2, 2],
    ]

    private static func power(_ exponent: Int) -> Int {
        var result = 1, base = 45, e = exponent
        while e > 0 {
            if e & 1 != 0 { result = result * base % 257 }
            base = base * base % 257
            e >>= 1
        }
        return result
    }

    private static func selected(_ i: Int) -> Bool { (0x9999 & (1 << i)) != 0 }

    private static func mix(_ a: UInt8, _ b: UInt8, _ i: Int) -> UInt8 {
        selected(i) ? a ^ b : a &+ b
    }

    static func response(to challenge: [UInt8]) -> [UInt8] {
        precondition(challenge.count == 16)
        let exp = (0..<256).map { UInt8(truncatingIfNeeded: power($0)) }
        var log = [UInt8](repeating: 128, count: 256)
        for i in 1..<256 {
            let e = power(i)
            if e != 256 { log[e] = UInt8(i) }
        }
        var key = challenge
        key[15] ^= 6
        var register = key + [key.reduce(0, ^)]
        var keys = [key]
        for k in 1...16 {
            register = register.map { ($0 << 5) | ($0 >> 3) }
            var roundKey: [UInt8] = []
            for i in 0..<16 {
                let exponent = 17 * (k + 1) + i + 1
                let bias = UInt8(truncatingIfNeeded: power(power(exponent)))
                roundKey.append(register[(k + i) % 17] &+ bias)
            }
            keys.append(roundKey)
        }
        var result = plaintext
        for round in 0..<8 {
            if round == 2 {
                result = (0..<16).map { mix(result[$0], plaintext[$0], $0) }
            }
            result = (0..<16).map { mix(result[$0], keys[round * 2][$0], $0) }
            result = (0..<16).map { selected($0) ? exp[Int(result[$0])] : log[Int(result[$0])] }
            result = (0..<16).map { i in
                selected(i) ? keys[round * 2 + 1][i] &+ result[i] : keys[round * 2 + 1][i] ^ result[i]
            }
            let previous = result
            result = (0..<16).map { i in
                UInt8(truncatingIfNeeded: (0..<16).reduce(0) { $0 + coefficients[i][$1] * Int(previous[$1]) })
            }
        }
        return (0..<16).map { mix(keys[16][$0], result[$0], $0) }
    }
}