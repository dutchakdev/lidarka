import Foundation

/// What the launch-time recovery did with captures the app died in.
public struct RecoveryReport: Equatable, Sendable {
    /// Kept: `capturing` with frames became `captured`, flagged `capture-interrupted`.
    public var recovered: [UUID]
    /// Deleted: `capturing` without a single frame (nothing to keep).
    public var removed: [UUID]

    public init(recovered: [UUID] = [], removed: [UUID] = []) {
        self.recovered = recovered
        self.removed = removed
    }

    public var isEmpty: Bool { recovered.isEmpty && removed.isEmpty }
}

extension ScanLibrary {
    /// Run once per launch, before any capture starts: a scan still `capturing` was interrupted
    /// by a crash or a kill. With frames it becomes `captured` (process later) and carries
    /// `failure.code = capture-interrupted`, so the library shows «Відновили» until acknowledged;
    /// without frames the empty bundle is deleted. Unreadable bundles are left alone.
    @discardableResult
    public func recoverInterruptedCaptures(now: Date = Date(), fileManager: FileManager = .default) -> RecoveryReport {
        removeAbandonedStaging(now: now, fileManager: fileManager)
        var report = RecoveryReport()
        guard let folders = try? bundleFolders(fileManager: fileManager) else { return report }
        for folder in folders {
            let bundle = ScanBundle(root: folder)
            guard var manifest = try? bundle.readManifest(), manifest.status == .capturing else { continue }
            if Self.frameCount(in: bundle, fileManager: fileManager) > 0 {
                manifest.status = .captured
                manifest.failure = ScanFailure(code: ScanFailure.captureInterrupted, at: now)
                if (try? bundle.write(manifest)) != nil {
                    report.recovered.append(manifest.id)
                }
            } else if (try? fileManager.removeItem(at: bundle.root)) != nil {
                report.removed.append(manifest.id)
            }
        }
        report.recovered.sort { $0.uuidString < $1.uuidString }
        report.removed.sort { $0.uuidString < $1.uuidString }
        return report
    }

    /// Bundles `addScan` was still putting together when the app died: copies of files the person has
    /// elsewhere, and no screen shows them or their size. One touched in the last minute may be an
    /// import running right now.
    private func removeAbandonedStaging(now: Date, fileManager: FileManager) {
        let staged = (try? fileManager.contentsOfDirectory(
            at: stagingRoot, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in staged {
            let touched = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let touched, now.timeIntervalSince(touched) > 60 { try? fileManager.removeItem(at: folder) }
        }
    }

    /// The «Відновили» banner was dismissed: drops the `capture-interrupted` flag of these scans.
    /// Scans that are gone or no longer flagged are skipped.
    public func acknowledgeRecovery(_ ids: [UUID], fileManager: FileManager = .default) {
        for id in ids {
            let bundle = bundle(for: id)
            guard var manifest = try? bundle.readManifest(),
                  manifest.failure?.code == ScanFailure.captureInterrupted
            else { continue }
            manifest.failure = nil
            try? bundle.write(manifest)
        }
    }
}
