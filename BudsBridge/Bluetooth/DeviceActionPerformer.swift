import Foundation
import IOBluetooth
import IOKit

/// Asks the system to connect or disconnect a paired device.
///
/// `IOBluetoothDevice`'s connect and disconnect calls are synchronous and can
/// block until the page timeout when a device is out of range, so they run on a
/// private queue and the controller only learns whether the system accepted the
/// request. Whether the link actually comes up is decided by the device report,
/// never by this return value.
protocol BluetoothDeviceActionPerforming: AnyObject {
    func setConnected(
        _ connected: Bool,
        forAddress address: String,
        completion: @escaping @Sendable (Bool) -> Void
    )
}

enum BluetoothDeviceActionTargeting {
    static func matches(reported: String?, wanted: String) -> Bool {
        let wantedAddress = BluetoothBatteryReader.normalizedAddress(wanted)
        guard !wantedAddress.isEmpty else { return false }
        return BluetoothBatteryReader.normalizedAddress(reported ?? "") == wantedAddress
    }
}

final class IOBluetoothDeviceActionPerformer: @unchecked Sendable, BluetoothDeviceActionPerforming {
    private let queue = DispatchQueue(
        label: "BudsBridge.IOBluetoothDeviceActionPerformer",
        qos: .userInitiated
    )

    func setConnected(
        _ connected: Bool,
        forAddress address: String,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        queue.async {
            let target = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?
                .first { BluetoothDeviceActionTargeting.matches(reported: $0.addressString, wanted: address) }
            guard let target else {
                completion(false)
                return
            }
            let result = connected ? target.openConnection() : target.closeConnection()
            completion(result == kIOReturnSuccess)
        }
    }
}
