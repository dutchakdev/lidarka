import ARKit
import QuickLook
import UIKit

/// S21 · the model in AR Quick Look at its real size: content scaling is off, so a pinch cannot
/// resize it («Модель у реальному розмірі: порівняй з оригіналом»). Presented by UIKit over the
/// current screen so Quick Look's own close button returns here.
@MainActor
final class ARQuickLookPresenter: NSObject, QLPreviewControllerDataSource, @preconcurrency QLPreviewControllerDelegate {
    static let shared = ARQuickLookPresenter()

    /// UserDefaults: the first-entry hint was shown.
    static let hintShownKey = "viewer.arHintShown"

    private var item: ARQuickLookPreviewItem?

    /// The item AR Quick Look opens: the USDZ at true scale. (`ARQuickLookPreviewItem` has no
    /// title of its own; Quick Look shows the file's.)
    static func previewItem(for url: URL) -> ARQuickLookPreviewItem {
        let item = ARQuickLookPreviewItem(fileAt: url)
        item.allowsContentScaling = false
        return item
    }

    func present(_ url: URL) {
        guard let presenter = FileHandoff.topViewController() else { return }
        item = Self.previewItem(for: url)
        let controller = QLPreviewController()
        controller.dataSource = self
        controller.delegate = self
        presenter.present(controller, animated: true)
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
        item == nil ? 0 : 1
    }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
        item ?? ARQuickLookPreviewItem(fileAt: URL(filePath: "/"))
    }

    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        item = nil
    }
}
