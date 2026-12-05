import AVFoundation
import CallKit
import Foundation
import ScanCore
import UIKit

/// Watches the device for S29 while the camera screen is up and reports to the model: heat
/// (`ProcessInfo.thermalState`), battery and free space (sampled every 5 s), phone calls (CallKit)
/// and camera interruptions (`AVCaptureSession.wasInterruptedNotification`, which the capture
/// stack posts for the camera it holds).
@MainActor
final class CaptureMonitors {
    static let sampleInterval: Duration = .seconds(5)

    private let libraryRoot: URL
    private weak var model: CaptureModel?
    private var tokens: [any NSObjectProtocol] = []
    private var sampling: Task<Void, Never>?
    private let callObserver = CXCallObserver()
    private let callDelegate = CallDelegate()
    private var wasMonitoringBattery = false

    init(libraryRoot: URL) {
        self.libraryRoot = libraryRoot
    }

    func start(reportingTo model: CaptureModel) {
        guard tokens.isEmpty else { return }
        self.model = model
        let center = NotificationCenter.default

        // Read the state before observing, or the notification never arrives (Apple).
        model.thermalStateChanged(CaptureThermalState(ProcessInfo.processInfo.thermalState))
        tokens.append(center.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            let state = CaptureThermalState(ProcessInfo.processInfo.thermalState)
            MainActor.assumeIsolated { self?.model?.thermalStateChanged(state) }
        })

        tokens.append(center.addObserver(
            forName: AVCaptureSession.wasInterruptedNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let raw = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue
            let reason = raw.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
            let byOtherApp = reason == .videoDeviceInUseByAnotherClient
                || reason == .videoDeviceNotAvailableWithMultipleForegroundApps
            let bySystemPressure = reason == .videoDeviceNotAvailableDueToSystemPressure
            guard byOtherApp || bySystemPressure else { return }
            MainActor.assumeIsolated {
                self?.model?.cameraInterrupted(byOtherApp: byOtherApp, bySystemPressure: bySystemPressure)
            }
        })
        tokens.append(center.addObserver(
            forName: AVCaptureSession.interruptionEndedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.model?.cameraInterruptionEnded() }
        })

        callDelegate.onChange = { [weak model] isActive in model?.callChanged(isActive: isActive) }
        callObserver.setDelegate(callDelegate, queue: .main)

        let device = UIDevice.current
        wasMonitoringBattery = device.isBatteryMonitoringEnabled
        device.isBatteryMonitoringEnabled = true
        sampling = Task { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                try? await Task.sleep(for: Self.sampleInterval)
            }
        }
    }

    func stop() {
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        tokens = []
        sampling?.cancel()
        sampling = nil
        callObserver.setDelegate(nil, queue: nil)
        UIDevice.current.isBatteryMonitoringEnabled = wasMonitoringBattery
        model = nil
    }

    private func sample() {
        guard let model else { return }
        let device = UIDevice.current
        model.batteryChanged(
            level: Double(device.batteryLevel),
            isCharging: device.batteryState == .charging || device.batteryState == .full)
        model.freeSpaceChanged(Self.freeBytes(at: libraryRoot))
    }

    /// Free space for important data on the library's volume (what iOS would free up for us).
    nonisolated static func freeBytes(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

/// CallKit's delegate, delivered on the main queue.
@MainActor
private final class CallDelegate: NSObject, CXCallObserverDelegate {
    var onChange: (@MainActor (Bool) -> Void)?

    nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        let isActive = !call.hasEnded
        MainActor.assumeIsolated { onChange?(isActive) }
    }
}
