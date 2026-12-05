import Foundation
import UserNotifications
import os

/// Tells the person about results while Lidarka is not on screen.
@MainActor
protocol ProcessingNotifying: AnyObject {
    /// Asks for permission once in the app's life, when the first job starts. Never awaited.
    func requestPermissionOnce()
    func modelReady(scan: UUID, name: String, thumbnail: URL?)
    func processingFailed(scan: UUID, name: String, reason: String)
}

/// Local notifications through `UNUserNotificationCenter`. The permission prompt comes at the
/// first processing job (the moment a «Модель готова» is worth something), once: a refusal is
/// respected and never asked again. Posting without permission is a silent no-op of the system.
@MainActor
final class LocalNotifier: ProcessingNotifying {
    nonisolated static let askedKey = "processing.notificationsAsked"
    nonisolated static let threadIdentifier = "processing"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func requestPermissionOnce() {
        guard !defaults.bool(forKey: Self.askedKey) else { return }
        defaults.set(true, forKey: Self.askedKey)
        Task.detached(priority: .utility) {
            await Self.requestAuthorization()
        }
    }

    func modelReady(scan: UUID, name: String, thumbnail: URL?) {
        let title = String(localized: "Model ready")
        let body = String(localized: "“\(name)” is ready to view.")
        Task.detached(priority: .utility) {
            await Self.post(id: scan, title: title, body: body, thumbnail: thumbnail)
        }
    }

    func processingFailed(scan: UUID, name: String, reason: String) {
        let title = String(localized: "Couldn't process “\(name)”")
        Task.detached(priority: .utility) {
            await Self.post(id: scan, title: title, body: reason, thumbnail: nil)
        }
    }

    nonisolated private static func requestAuthorization() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            ProcessingLog.logger.error("notifications: \(String(describing: error), privacy: .public)")
        }
    }

    nonisolated private static func post(id: UUID, title: String, body: String, thumbnail: URL?) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = threadIdentifier
        content.userInfo = ["scan": id.uuidString]
        // The system moves an attachment's file into its own store: hand it a copy.
        if let thumbnail, let copy = copyForAttachment(thumbnail),
           let attachment = try? UNNotificationAttachment(identifier: "thumbnail", url: copy, options: nil) {
            content.attachments = [attachment]
        }
        let request = UNNotificationRequest(identifier: "processing.\(id.uuidString)", content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            ProcessingLog.logger.error("notifications: \(String(describing: error), privacy: .public)")
        }
    }

    nonisolated private static func copyForAttachment(_ url: URL) -> URL? {
        let copy = FileManager.default.temporaryDirectory
            .appending(path: "notification-\(UUID().uuidString)")
            .appendingPathExtension(url.pathExtension.isEmpty ? "jpg" : url.pathExtension)
        return (try? FileManager.default.copyItem(at: url, to: copy)) != nil ? copy : nil
    }
}
