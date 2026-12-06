import Foundation

/// Runs the single bounded `system_profiler` read that supplies both the paired
/// device list and the battery levels.
///
/// The process is a subprocess, so it can wedge; a watchdog terminates it rather
/// than letting a stuck profiler block the refresh queue forever.
enum BluetoothSystemProfiler {

    static let readTimeout: TimeInterval = 6

    static func read() -> BluetoothReport? {
        guard let data = run() else { return nil }
        guard let devices = BluetoothPairedDeviceReader.parse(json: data) else { return nil }
        return BluetoothReport(
            devices: devices,
            batteryLevels: BluetoothBatteryReader.parse(json: data)
        )
    }

    private static func run() -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["-json", "SPBluetoothDataType"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let box = DataBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            done.signal()
        }

        if done.wait(timeout: .now() + readTimeout) == .timedOut {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        return box.data
    }
}

private final class DataBox: @unchecked Sendable {
    var data: Data?
}
