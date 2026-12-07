import LidarkaUI
import ScanCore
import SwiftUI

/// The rename prompt and the delete confirmation for a scan, shared by the library (context menu,
/// VoiceOver actions) and the details sheet. Set `renaming` or `deleting` to show one.
struct ScanEditPrompts: ViewModifier {
    @Binding var renaming: LibraryScan?
    @Binding var deleting: LibraryScan?
    var onDeleted: () -> Void = {}

    @Environment(LibraryModel.self) private var model
    @State private var draft = ""
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var failure: ScanEditFailure?
    @State private var showsFailure = false

    func body(content: Content) -> some View {
        content
            .onChange(of: renaming?.id) { _, id in
                guard id != nil else { return }
                draft = renaming?.manifest.name ?? ""
                isRenaming = true
            }
            .onChange(of: isRenaming) { _, shown in
                if !shown { renaming = nil }
            }
            .alert(Text("Rename scan"), isPresented: $isRenaming, presenting: renaming) { item in
                TextField(text: $draft) { Text("Name") }
                Button(role: .cancel) {} label: { Text("Cancel") }
                Button {
                    rename(item)
                } label: {
                    Text("Save")
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .onChange(of: deleting?.id) { _, id in
                if id != nil { isDeleting = true }
            }
            .onChange(of: isDeleting) { _, shown in
                if !shown { deleting = nil }
            }
            .confirmationDialog(
                Text("Delete this scan?"), isPresented: $isDeleting, titleVisibility: .visible, presenting: deleting
            ) { item in
                Button(role: .destructive) {
                    delete(item)
                } label: {
                    Text("Delete scan")
                }
            } message: { item in
                Text("“\(item.manifest.name)” and all its files (\(ScanFormat.bytes(item.usage.total))) will be deleted. This can't be undone.")
            }
            .alert(Text("Couldn't change the scan"), isPresented: $showsFailure, presenting: failure) { _ in
                Button(role: .cancel) {} label: { Text("OK") }
            } message: { failure in
                failure.message
            }
    }

    private func show(_ error: any Error) {
        failure = ScanEditFailure(error)
        showsFailure = true
    }

    private func rename(_ item: LibraryScan) {
        let name = draft
        Task {
            do {
                try await model.rename(item.id, to: name)
            } catch {
                show(error)
            }
        }
    }

    private func delete(_ item: LibraryScan) {
        Task {
            do {
                try await model.delete(item.id)
                ThumbnailCache.shared.removeAll()
                Announcer.post(String(localized: "Scan deleted"))
                onDeleted()
            } catch {
                show(error)
            }
        }
    }
}

extension View {
    func scanEditPrompts(
        renaming: Binding<LibraryScan?>, deleting: Binding<LibraryScan?>, onDeleted: @escaping () -> Void = {}
    ) -> some View {
        modifier(ScanEditPrompts(renaming: renaming, deleting: deleting, onDeleted: onDeleted))
    }
}

/// A failed change, worded for people.
struct ScanEditFailure: Identifiable {
    let id = UUID()
    let message: Text

    init(_ error: any Error) {
        if let version = error as? ModelVersionError {
            switch version {
            case .notFound: message = Text(VersionsL10n.notFound)
            case .original: message = Text(VersionsL10n.originalStays)
            }
            return
        }
        switch error as? ScanLibraryError {
        case .emptyName: message = Text("The name can't be empty.")
        case .notFound: message = Text("This scan is no longer in the library.")
        case .busy: message = Text("The scan is being captured or processed. Try again when it's done.")
        case .noRawData: message = Text("This scan has no raw data left.")
        case .noModel: message = Text("This scan has no model yet, so its raw data is the only copy and stays.")
        case nil: message = Text(verbatim: error.localizedDescription)
        }
    }
}
