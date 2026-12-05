import Foundation
import ScanCore
import SwiftUI
import UIKit

/// What build this is: the version, the build number and the git commit the dispatcher embeds in
/// Info.plist (`LidarkaCommit`, from `scripts/ci/common.sh`); "unknown" in a build made otherwise.
enum BuildInfo {
    static let commitKey = "LidarkaCommit"

    static var version: String { Bundle.main.marketingVersion }
    static var build: String { Bundle.main.buildNumber }

    static var commit: String {
        commit(from: Bundle.main.object(forInfoDictionaryKey: commitKey) as? String)
    }

    /// A short hex commit, or "unknown" (missing, empty, an unexpanded `$(…)`).
    static func commit(from value: String?) -> String {
        guard let value = value?.trimmingCharacters(in: .whitespaces),
              (7...40).contains(value.count), value.allSatisfy(\.isHexDigit)
        else { return "unknown" }
        return value.lowercased()
    }

    /// Debug and TestFlight builds (`LIDARKA_INTERNAL`).
    static var isInternal: Bool { InternalTools.isEnabled }
}

/// The device and build now: the journal's `session_start` record and the report's header. Model
/// identifier, iOS, locale, power and heat, free disk and memory; nothing personal. Any thread.
enum SessionHeader {
    static func current(fileManager: FileManager = .default) -> Log.Fields {
        let process = ProcessInfo.processInfo
        let system = process.operatingSystemVersion
        var fields: Log.Fields = [
            DiagnosticsHeader.version: .string(BuildInfo.version),
            DiagnosticsHeader.build: .string(BuildInfo.build),
            DiagnosticsHeader.commit: .string(BuildInfo.commit),
            DiagnosticsHeader.internalBuild: .bool(BuildInfo.isInternal),
            DiagnosticsHeader.system: .string("\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"),
            DiagnosticsHeader.device: .string(DeviceProbe.modelIdentifier()),
            DiagnosticsHeader.locale: .string(Locale.current.identifier),
            DiagnosticsHeader.lowPower: .bool(process.isLowPowerModeEnabled),
            DiagnosticsHeader.thermal: .string(thermalName(process.thermalState)),
            DiagnosticsHeader.memory: .int(Int(clamping: process.physicalMemory)),
        ]
        // Free space: shown on the report screen before anything is shared (privacy manifest 7D9E.1).
        if let free = CaptureMonitors.freeBytes(at: .documentsDirectory) {
            fields[DiagnosticsHeader.freeDisk] = .int(Int(free))
        }
        return fields
    }

    static func thermalName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}

/// Starts the journal at launch and logs what the whole app goes through: the session header,
/// scene phases, memory warnings, heat and Low Power Mode, and MetricKit's payloads.
@MainActor
enum AppDiagnostics {
    private static var isStarted = false
    private static var tokens: [any NSObjectProtocol] = []
    private static var phase: ScenePhase?

    static func start() {
        guard !isStarted else { return }
        isStarted = true
        _ = AppUptime.launch
        let id = UUID()
        let started = Date()
        DiagnosticsSink.shared.queue.async { DiagnosticsLocation.prepare() }
        DiagnosticsSink.shared.start(
            directory: DiagnosticsLocation.journal, id: id, startedAt: started,
            header: {
                var fields = SessionHeader.current()
                fields[DiagnosticsHeader.launch] = .int(AppSession.launchNumberValue)
                return fields
            })
        observe()
        MetricKitReceiver.shared.start()
    }

    static func scenePhaseChanged(_ newPhase: ScenePhase) {
        guard newPhase != phase else { return }
        phase = newPhase
        let name: String
        switch newPhase {
        case .active: name = "active"
        case .inactive: name = "inactive"
        case .background: name = "background"
        @unknown default: name = "unknown"
        }
        Log.app.info("app_phase", "", ["phase": .string(name)])
        if newPhase == .background { DiagnosticsSink.shared.flush() }
    }

    private static func observe() {
        let center = NotificationCenter.default
        tokens.append(center.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
        ) { _ in
            var fields: Log.Fields = [:]
            if let available = QuickLidarMemory.available() { fields["available_mb"] = .megabytes(available) }
            Log.app.warning("memory_warning", "", fields)
            DiagnosticsSink.shared.flush()
        })
        tokens.append(center.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil
        ) { _ in
            let state = ProcessInfo.processInfo.thermalState
            let fields: Log.Fields = ["thermal": .string(SessionHeader.thermalName(state))]
            if state == .serious || state == .critical {
                Log.app.warning("thermal_state", "", fields)
            } else {
                Log.app.info("thermal_state", "", fields)
            }
        })
        tokens.append(center.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: nil
        ) { _ in
            Log.app.info("low_power", "", ["enabled": .bool(ProcessInfo.processInfo.isLowPowerModeEnabled)])
        })
        tokens.append(center.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in
            Log.app.info("app_terminate")
            DiagnosticsSink.shared.flush()
        })
    }
}

extension AppSession {
    /// This launch's number (1 for the first), read off the main actor.
    nonisolated static var launchNumberValue: Int {
        UserDefaults.standard.integer(forKey: AppSettings.Key.launches)
    }
}
