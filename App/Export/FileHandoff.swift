import UIKit
import UniformTypeIdentifiers

/// Hands exported files to the system (S20 «Куди»): the share sheet (AirDrop, Messages, slicer
/// apps…) or «Зберегти у Files» through the document picker, which keeps the files' exact names
/// and can take several files of different types at once. Presented by UIKit over the topmost
/// screen (the export sheet).
@MainActor
final class FileHandoff: NSObject, UIDocumentPickerDelegate {
    enum Outcome: Equatable {
        case shared
        case saved
        case cancelled
    }

    static let shared = FileHandoff()

    private var completion: (@MainActor (Outcome) -> Void)?

    func share(_ urls: [URL], completion: @escaping @MainActor (Outcome) -> Void) {
        guard let presenter = Self.topViewController() else { return completion(.cancelled) }
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            Task { @MainActor in completion(completed ? .shared : .cancelled) }
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 80, width: 1, height: 1)
            popover.permittedArrowDirections = .down
        }
        presenter.present(controller, animated: true)
    }

    func saveToFiles(_ urls: [URL], completion: @escaping @MainActor (Outcome) -> Void) {
        guard let presenter = Self.topViewController() else { return completion(.cancelled) }
        self.completion = completion
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        completion?(.saved)
        completion = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completion?(.cancelled)
        completion = nil
    }

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
