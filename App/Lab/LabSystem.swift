import Darwin
import Foundation
import UIKit
import os

/// Readings of the process and the device for the lab's resource samples (Q5).
enum LabSystem {
    /// `task_vm_info.phys_footprint`, the memory jetsam counts against the app. `task_self_trap()`
    /// instead of the `mach_task_self_` global (not concurrency-safe in Swift 6); the send right it
    /// adds is released again.
    static func physFootprintBytes() -> UInt64? {
        let task = task_self_trap()
        defer { mach_port_deallocate(task, task) }
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(task, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }

    /// `os_proc_available_memory()`: what is left before jetsam; nil where it reads 0 (the
    /// Simulator has no limit).
    static func availableMemoryBytes() -> UInt64? {
        let available = os_proc_available_memory()
        return available > 0 ? UInt64(available) : nil
    }

    static func thermalStateName(_ state: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown(\(state.rawValue))"
        }
    }

    /// The battery in per cent, or nil where unknown (the Simulator). Turns monitoring on.
    @MainActor
    static func batteryPercent() -> Double? {
        let device = UIDevice.current
        if !device.isBatteryMonitoringEnabled { device.isBatteryMonitoringEnabled = true }
        let level = device.batteryLevel
        return level >= 0 ? LabMath.round(Double(level) * 100, places: 0) : nil
    }

    @MainActor
    static func sample(t: Double, phase: String) -> ResourceSample {
        ResourceSample(
            t: LabMath.round(t),
            footprintMB: physFootprintBytes().map { LabMath.round(Double($0) / 1_048_576, places: 1) },
            availableMB: availableMemoryBytes().map { LabMath.round(Double($0) / 1_048_576, places: 1) },
            thermal: thermalStateName(),
            batteryPercent: batteryPercent(),
            phase: phase)
    }

    static func directorySize(_ url: URL) -> (files: Int, bytes: Int64) {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        else { return (0, 0) }
        var files = 0
        var bytes: Int64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true
            else { continue }
            files += 1
            bytes += Int64(values.fileSize ?? 0)
        }
        return (files, bytes)
    }

    /// Images the capture wrote (HEIC, JPEG or PNG at the top of `Images/`).
    static func imageCount(_ url: URL) -> (files: Int, bytes: Int64) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)
        else { return (0, 0) }
        var count = 0
        var bytes: Int64 = 0
        for file in files where ["heic", "jpg", "jpeg", "png"].contains(file.pathExtension.lowercased()) {
            count += 1
            bytes += Int64((try? file.resourceValues(forKeys: Set(keys)))?.fileSize ?? 0)
        }
        return (count, bytes)
    }

    static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
}
