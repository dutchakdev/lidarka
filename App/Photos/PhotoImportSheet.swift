import LidarkaUI
import PhotosUI
import ScanCore
import SwiftUI
import UniformTypeIdentifiers

/// «Модель із фото» (photogrammetry): photos from the library or Files, taken with any camera, become a
/// scan in the queue. On a device that can't reconstruct the sheet says so and what works instead: the
/// entry is there on every device. Not in the design PDF: it follows the export sheet's header and
/// footer (sheet 15) and the capture tips' rows.
struct PhotoImportSheet: View {
    /// The new scan, already queued.
    let onCreated: (UUID) -> Void
    /// Photos already picked when it opens (the screenshot mode).
    var samples: [URL] = []

    @Environment(LibraryModel.self) private var library
    @Environment(\.deviceProbe) private var probe
    @Environment(\.dismiss) private var dismiss
    @State private var model = PhotoImportModel()
    @State private var picked: [PhotosPickerItem] = []
    @State private var isChoosingFiles = false
    @State private var showsCompatibleDevices = false
    @State private var failed = false

    private var isSupported: Bool { probe.capabilities.supportsPhotogrammetry }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.x6) {
                    if isSupported {
                        subject
                        picking
                    } else {
                        unsupported
                    }
                    tips
                }
                .frame(maxWidth: LayoutMetrics.readableWidth)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.x6)
            }
            if isSupported { footer }
        }
        .background(.token(.bgPrimary))
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(!model.photos.isEmpty || model.isBusy)
        .task {
            if !samples.isEmpty, model.photos.isEmpty { model.add(files: samples) }
        }
        .onDisappear { model.close() }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            model.add(items)
            // The next pick adds to these.
            picked = []
        }
        .fileImporter(
            isPresented: $isChoosingFiles, allowedContentTypes: [.image, .folder], allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result { model.add(files: urls) }
        }
        .sheet(isPresented: $showsCompatibleDevices) { CompatibleDevicesSheet() }
        .alert(Text(PhotosL10n.failedTitle), isPresented: $failed) {
            Button(role: .cancel) {} label: { Text(ViewerL10n.ok) }
        } message: {
            Text(PhotosL10n.failedMessage)
        }
    }

    private var header: some View {
        HStack(spacing: Spacing.x3) {
            Text(PhotosL10n.title)
                .font(Typography.title2)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(.circleIcon)
                .accessibilityLabel(Text(ViewerL10n.close))
                // The photos are on their way into the scan.
                .disabled(model.isCreating)
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.x6)
        .padding(.bottom, Spacing.x4)
    }

    private var unsupported: some View {
        Banner(
            .info, title: Text(PhotosL10n.unsupportedTitle), message: Text(PhotosL10n.unsupportedMessage),
            systemImage: "photo.on.rectangle.angled", actionTitle: Text("Compatible devices")
        ) {
            showsCompatibleDevices = true
        }
    }

    // MARK: What and which

    private var subject: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            Text(PhotosL10n.subject)
                .font(Typography.headline)
                .foregroundStyle(.token(.fgPrimary))
            PillPicker(
                selection: $model.subject,
                options: PhotoSubject.allCases.map { .init($0, title: Text(PhotosL10n.title(of: $0))) }
            )
            .accessibilityLabel(Text(PhotosL10n.subject))
            Text(PhotosL10n.detail(of: model.subject))
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgSecondary))
        }
    }

    private var picking: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            if !model.photos.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Text(PhotosL10n.count(model.photos.count))
                        .font(Typography.headline)
                        .foregroundStyle(.token(.fgPrimary))
                    Spacer(minLength: Spacing.x2)
                    Button {
                        Task { await model.removeAll() }
                    } label: {
                        Text(PhotosL10n.removeAll)
                            .font(Typography.subheadlineEmphasized)
                    }
                    .tint(Color.token(.fgPrimary))
                    .disabled(model.isBusy)
                }
                strip
            }
            if let loading = model.loading {
                ProgressBar(value: Double(loading.done) / Double(max(loading.total, 1)))
                    .accessibilityLabel(Text(PhotosL10n.reading))
                    .accessibilityValue(Text(verbatim: "\(loading.done) / \(loading.total)"))
            } else if let readiness = PhotosL10n.readiness(model.readiness) {
                Text(readiness)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }
            if model.skipped.unusable > 0, model.loading == nil {
                note(PhotosL10n.skipped(model.skipped.unusable))
            }
            if model.skipped.overLimit > 0 {
                note(PhotosL10n.overLimit(model.limit))
            }
            // The label's closure isn't the main actor's: it gets the text, not the model.
            let choose = model.photos.isEmpty ? PhotosL10n.choose : PhotosL10n.addMore
            PhotosPicker(
                selection: $picked, maxSelectionCount: max(model.limit - model.photos.count, 1), selectionBehavior: .ordered,
                matching: .images, preferredItemEncoding: .current
            ) {
                Label { Text(choose) } icon: { Image(systemName: "photo.on.rectangle") }
            }
            .buttonStyle(.secondary)
            .disabled(model.isBusy || model.photos.count >= model.limit)
            Button { isChoosingFiles = true } label: {
                Label { Text(PhotosL10n.fromFiles) } icon: { Image(systemName: "folder") }
            }
            .buttonStyle(.secondary)
            .disabled(model.isBusy || model.photos.count >= model.limit)
        }
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: Spacing.x2) {
                ForEach(model.photos) { PhotoThumbnail(url: $0.url) }
            }
        }
        .frame(height: PhotoThumbnail.side)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .accessibilityHidden(true)
    }

    private func note(_ text: LocalizedStringResource) -> some View {
        Label { Text(text) } icon: { Image(systemName: "info.circle") }
            .font(Typography.footnote)
            .foregroundStyle(.token(.fgSecondary))
    }

    // MARK: Tips

    private var tips: some View {
        VStack(alignment: .leading, spacing: Spacing.x4) {
            Text(PhotosL10n.tips)
                .font(Typography.headline)
                .foregroundStyle(.token(.fgPrimary))
            ForEach(PhotosL10n.tipRows) { row in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.x3) {
                    Image(systemName: row.systemImage)
                        .font(Typography.headline)
                        .foregroundStyle(.token(.fgPrimary))
                        .frame(width: Spacing.x6)
                        .accessibilityHidden(true)
                    Text(row.text)
                        .font(Typography.subheadline)
                        .foregroundStyle(.token(.fgSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Create

    private var footer: some View {
        VStack(spacing: Spacing.x2) {
            Button {
                Task { await create() }
            } label: {
                Text(PhotosL10n.create)
            }
            .buttonStyle(.primary(isLoading: model.isCreating))
            .disabled(!model.canCreate)
            Text(PhotosL10n.privacy)
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgSecondary))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.x3)
        .padding(.bottom, Spacing.x2)
        .background(.token(.bgPrimary))
    }

    private func create() async {
        let device = CaptureDevice(model: probe.model, systemVersion: probe.systemVersion, tier: probe.capabilities.tier)
        do {
            onCreated(try await model.create(library: library.library, device: device))
        } catch {
            Log.importing.error("photos_scan_failed", error: error)
            failed = true
        }
    }
}

/// One picked photo, decoded small.
private struct PhotoThumbnail: View {
    static let side = 72.0

    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.token(.bgSecondary))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(.rect(cornerRadius: Radius.thumbnail, style: .continuous))
        .task {
            let url = url
            let decoded = await Task.detached(priority: .utility) {
                (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap { ImageCoding.cgImage(from: $0, maxPixelSide: 216) }
                    .map { UIImage(cgImage: $0) }
            }.value
            image = decoded
        }
    }
}
