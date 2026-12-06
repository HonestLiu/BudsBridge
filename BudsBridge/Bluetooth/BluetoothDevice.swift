import Foundation

/// The `0x200F` / `0x004C` hexadecimal strings the system report carries for a
/// device's vendor and product ID.
enum BluetoothHexIdentifier {
    static func value(from text: String?) -> Int? {
        var digits = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if digits.hasPrefix("0x") { digits.removeFirst(2) }
        guard !digits.isEmpty, digits.allSatisfy(\.isHexDigit) else { return nil }
        return Int(digits, radix: 16)
    }
}

/// One paired Bluetooth device, as `system_profiler` reports it.
struct BluetoothDevice: Identifiable, Equatable, Sendable {
    /// The raw `device_address` the report carries.
    let id: String
    let name: String
    let kind: BluetoothDeviceKind
    let isConnected: Bool
    let airPodsModel: AirPodsModel?
    let vendorID: Int?
    let productID: Int?

    var normalizedAddress: String {
        BluetoothBatteryReader.normalizedAddress(id)
    }

    var isAudio: Bool {
        kind.isAudio || airPodsModel != nil || isVivoAudio
    }

    /// AirPods lead the list and draw their own glyph even after a rename.
    var isAirPods: Bool {
        isAudio && (airPodsModel != nil || name.lowercased().contains("airpods"))
    }

    /// Whether the device speaks HUAWEI's vendor SPP noise-control protocol.
    /// The Bluetooth SIG company ID survives a rename; the name covers a report
    /// that omitted it, and a wrong guess fails closed in the transport.
    var isHuaweiAudio: Bool {
        guard isAudio else { return false }
        if let vendorID { return vendorID == 0x027D }
        let lowered = name.lowercased()
        return lowered.contains("freebuds")
            || lowered.contains("freelace")
            || lowered.contains("freeclip")
    }

    /// Whether the device speaks the Redmi / Xiaomi `FD2D` protocol.
    var isRedmiAudio: Bool {
        guard isAudio else { return false }
        if let vendorID { return vendorID == 0x2717 }
        let lowered = name.lowercased()
        return lowered.contains("redmi")
            || lowered.contains("xiaomi")
            || lowered.contains("buds 8")
    }

    /// Whether the device speaks the OPO v1 protocol used by OPPO / OnePlus /
    /// realme. Name evidence only, matched on whole tokens so `Lenco` or an
    /// `OnePlus 13` handset do not match.
    var isOppoAudio: Bool {
        guard isAudio else { return false }
        let tokens = Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if tokens.contains("oppo") || tokens.contains("enco") { return true }
        let isSiblingBrand = tokens.contains("oneplus")
            || tokens.contains("realme")
            || (tokens.contains("one") && tokens.contains("plus"))
        return isSiblingBrand && tokens.contains("buds")
    }

    /// Whether the device speaks Edifier's BLE control protocol.
    ///
    /// SimpleEdifier drives the W820NB family over a BLE GATT service. The BLE
    /// control link advertises as "EDIFIER BLE" and carries no address, so the
    /// paired-device name is the only evidence available here.
    var isEdifierAudio: Bool {
        guard isAudio else { return false }
        let lowered = name.lowercased()
        return lowered.contains("edifier") || name.contains("漫步者")
    }

    /// Whether this is a vivo / iQOO TWS headset, which the app drives through
    /// its GAIA GATT session rather than a vendor SPP channel.
    var isVivoAudio: Bool {
        VivoModelCatalog.isFamilyName(name)
    }

    /// The SF Symbol this device is drawn with.
    var symbolName: String {
        if let airPodsModel { return airPodsModel.symbolName }
        let lowered = name.lowercased()
        if lowered.contains("speaker") || lowered.contains("soundbar") {
            return "hifispeaker"
        }
        if lowered.contains("headphone") || lowered.contains("headset")
            || lowered.contains("w820") || lowered.contains("w830") || lowered.contains("w860") {
            return "headphones"
        }
        if lowered.contains("buds") || lowered.contains("earbud")
            || lowered.contains("tws") || isVivoAudio {
            return "airpods.gen3"
        }
        return "headphones"
    }

    /// A row only earns a place in the panel when it is an audio device or one
    /// of the earbud families this app can drive.
    var isEarbudCandidate: Bool {
        isAudio || isHuaweiAudio || isRedmiAudio || isOppoAudio || isEdifierAudio || isVivoAudio
    }
}

// MARK: - Battery

/// One battery reading from the paired-device report.
///
/// `main` is a single-channel level (headphones, speakers); `left` / `right` /
/// `caseLevel` are the per-earbud channels AirPods-style devices report.
struct BluetoothBatteryLevel: Equatable, Sendable {
    let deviceAddress: String
    let main: Int?
    let left: Int?
    let right: Int?
    let caseLevel: Int?

    /// The lowest level the device reports, for the menu bar's low-battery tint.
    var lowestLevel: Int? {
        [main, left, right, caseLevel].compactMap { $0 }.min()
    }

    /// Compact text for a device row, or `nil` when no channel is readable.
    var summary: String? {
        var parts: [String] = []
        if let left { parts.append("L \(left)%") }
        if let right { parts.append("R \(right)%") }
        if let main, left == nil, right == nil { parts.append("\(main)%") }
        if let caseLevel { parts.append("仓 \(caseLevel)%") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

enum BluetoothBatteryReader {
    /// The identity the controller and every transport key on: uppercase hex
    /// only, so `AC:90:85:C2:9C:1F` and `ac-90-85-c2-9c-1f` are one device.
    static func normalizedAddress(_ address: String) -> String {
        address.filter(\.isHexDigit).uppercased()
    }

    /// Reads the battery levels out of a `system_profiler -json` report. Only
    /// connected entries carry a live level; a report that cannot be parsed is
    /// reported as an empty map.
    static func parse(json: Data) -> [String: BluetoothBatteryLevel] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let value = root["SPBluetoothDataType"] else {
            return [:]
        }
        let sections: [[String: Any]]
        if let list = value as? [[String: Any]] {
            sections = list
        } else if let single = value as? [String: Any] {
            sections = [single]
        } else {
            return [:]
        }

        var levels: [String: BluetoothBatteryLevel] = [:]
        var carried: Set<String> = []
        for section in sections {
            guard let devices = section["device_connected"] as? [[String: Any]] else { continue }
            for entry in devices {
                for value in entry.values {
                    guard let properties = value as? [String: Any],
                          let address = properties["device_address"] as? String,
                          !address.isEmpty else { continue }
                    let level = BluetoothBatteryLevel(
                        deviceAddress: address,
                        main: percentage(properties["device_batteryLevelMain"])
                            ?? percentage(properties["device_batteryLevel"]),
                        left: percentage(properties["device_batteryLevelLeft"]),
                        right: percentage(properties["device_batteryLevelRight"]),
                        caseLevel: percentage(properties["device_batteryLevelCase"])
                    )
                    guard level.summary != nil else { continue }
                    let key = normalizedAddress(address)
                    if !key.isEmpty {
                        guard carried.insert(key).inserted else { continue }
                    }
                    levels[key] = level
                }
            }
        }
        return levels
    }

    private static func percentage(_ value: Any?) -> Int? {
        let number: Double
        switch value {
        case let value as NSNumber:
            number = value.doubleValue
        case let value as String:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let withoutPercent = trimmed.hasSuffix("%")
                ? String(trimmed.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                : trimmed
            guard let parsed = Double(withoutPercent) else { return nil }
            number = parsed
        default:
            return nil
        }
        guard number.isFinite,
              number.rounded() == number,
              (0...100).contains(number) else { return nil }
        return Int(number)
    }
}

// MARK: - Paired device report

struct BluetoothReport: Sendable {
    let devices: [BluetoothDevice]
    let batteryLevels: [String: BluetoothBatteryLevel]
}

enum BluetoothPairedDeviceReader {

    /// Parses the paired-device database. `nil` means the report itself could
    /// not be read; an empty array means the Mac has no paired devices.
    static func parse(json: Data) -> [BluetoothDevice]? {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let value = root["SPBluetoothDataType"] else {
            return nil
        }
        let sections: [[String: Any]]
        if let list = value as? [[String: Any]] {
            sections = list
        } else if let single = value as? [String: Any] {
            sections = [single]
        } else {
            return nil
        }

        var devices: [BluetoothDevice] = []
        var listedAddresses: Set<String> = []
        // Connected collections are read first so a device caught mid-flight is
        // reported in the state that actually won.
        for section in sections {
            for (collectionKey, isConnected) in [
                ("device_connected", true),
                ("device_not_connected", false)
            ] {
                for entry in entries(from: section[collectionKey]) {
                    guard let properties = entry.properties,
                          let address = properties["device_address"] as? String,
                          !address.isEmpty,
                          !entry.name.isEmpty else { continue }
                    let key = BluetoothBatteryReader.normalizedAddress(address)
                    if !key.isEmpty {
                        guard listedAddresses.insert(key).inserted else { continue }
                    }
                    let productID = BluetoothHexIdentifier.value(
                        from: properties["device_productID"] as? String
                    )
                    let vendorID = BluetoothHexIdentifier.value(
                        from: properties["device_vendorID"] as? String
                    )
                    let device = BluetoothDevice(
                        id: address,
                        name: entry.name,
                        kind: BluetoothDeviceKindResolver.kind(properties: properties),
                        isConnected: isConnected,
                        airPodsModel: AirPodsModel(productID: productID, vendorID: vendorID),
                        vendorID: vendorID,
                        productID: productID
                    )
                    if device.isEarbudCandidate {
                        devices.append(device)
                    }
                }
            }
        }
        return devices
    }

    private static func entries(from value: Any?) -> [(name: String, properties: [String: Any]?)] {
        let rawEntries: [Any]
        if let list = value as? [Any] {
            rawEntries = list
        } else if let single = value as? [String: Any], !single.isEmpty {
            rawEntries = [single]
        } else {
            return []
        }
        return rawEntries.flatMap { rawEntry -> [(name: String, properties: [String: Any]?)] in
            guard let entry = rawEntry as? [String: Any] else { return [] }
            return entry.map { (name: $0.key, properties: $0.value as? [String: Any]) }
        }
    }
}
