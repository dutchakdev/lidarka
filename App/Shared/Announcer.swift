import UIKit

/// VoiceOver announcements for results that change no focused element («Скан видалено»).
enum Announcer {
    @MainActor
    static func post(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
    }
}
