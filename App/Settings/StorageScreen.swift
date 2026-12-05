import LidarkaUI
import ScanCore
import SwiftUI

/// S24 · Storage (sheet 16): Lidarka's share of the device, models / raw data / cache, raw data
/// older than 30 days, the largest scans, the cache. Confirmations quote the dry run's numbers.
struct StorageScreen: View {
    @Environment(LibraryModel.self) private var library
    @State private var model: StorageModel
    @State private var confirmsRawDeletion = false
    @State private var confirmsCacheClearing = false
    @State private var details: DetailsTarget?

    init(library: ScanLibrary, cacheURL: URL = LibraryLocation.caches) {
        _model = State(initialValue: StorageModel(library: library, cacheURL: cacheURL))
    }

    var body: some View {
        List {
            if let freed = model.lastFreedBytes {
                Section {
                    Banner(.success, title: Text("Freed \(ScanFormat.bytes(freed))"))
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            overviewSection
            rawDataSection
            if !model.largest.isEmpty {
                largestSection
            }
            cacheSection
        }
        .groupedListStyle()
        .navigationTitle(Text("Storage"))
        .task {
            await model.refresh()
        }
        .sheet(item: $details, onDismiss: { Task { await model.refresh() } }) { target in
            ScanDetailsSheet(id: target.id)
        }
        .confirmationDialog(
            Text("Delete raw data of \(model.rawCleanup.count) scans?"), isPresented: $confirmsRawDeletion,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                Task {
                    let result = await model.deleteOldRawData()
                    await library.refresh()
                    Announcer.post(String(localized: "Freed \(ScanFormat.bytes(result.freedBytes))"))
                }
            } label: {
                Text("Delete · \(ScanFormat.bytes(model.rawCleanup.bytes))")
            }
        } message: {
            Text("This frees \(ScanFormat.bytes(model.rawCleanup.bytes)). The models stay, but these scans can't be reprocessed.")
        }
        .confirmationDialog(Text("Clear the cache?"), isPresented: $confirmsCacheClearing, titleVisibility: .visible) {
            Button(role: .destructive) {
                Task {
                    let freed = await model.clearCache()
                    ThumbnailCache.shared.removeAll()
                    Announcer.post(String(localized: "Freed \(ScanFormat.bytes(freed))"))
                }
            } label: {
                Text("Clear cache · \(ScanFormat.bytes(model.cacheBytes))")
            }
        } message: {
            Text("Previews and temporary files. Lidarka rebuilds what it needs.")
        }
    }

    // MARK: Sections

    private var overviewSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.x4) {
                VStack(alignment: .leading, spacing: Spacing.x1) {
                    Text(verbatim: ScanFormat.bytes(model.totalBytes))
                        .font(Typography.title2)
                        .monospacedDigit()
                        .foregroundStyle(.token(.fgPrimary))
                    if let device = model.device {
                        Text("of \(ScanFormat.bytes(device.total)) on this device · \(ScanFormat.bytes(device.available)) free")
                            .font(Typography.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.token(.fgSecondary))
                    }
                }
                .accessibilityElement(children: .combine)
                StorageMeter(segments: [
                    .init(.models, bytes: model.modelBytes),
                    .init(.rawData, bytes: model.rawBytes),
                    .init(.cache, bytes: model.cacheBytes),
                ])
            }
            .padding(.vertical, Spacing.x3)
            .groupedListRow()
            .redacted(reason: model.isLoaded ? [] : .placeholder)
        }
    }

    private var rawDataSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.x2) {
                Text("Delete raw data older than \(StorageModel.rawDataAgeDays) days")
                    .font(Typography.headline)
                    .foregroundStyle(.token(.fgPrimary))
                if model.rawCleanup.isEmpty {
                    Text("Nothing to delete: no scan with a model has raw data that old.")
                        .font(Typography.subheadline)
                        .foregroundStyle(.token(.fgSecondary))
                } else {
                    Text("Frees \(ScanFormat.bytes(model.rawCleanup.bytes)). These scans can't be reprocessed after that.")
                        .font(Typography.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.token(.fgSecondary))
                    Button {
                        confirmsRawDeletion = true
                    } label: {
                        Text("Delete · \(model.rawCleanup.count) scans")
                    }
                    .buttonStyle(.destructive)
                    .disabled(model.isWorking)
                }
            }
            .padding(.vertical, Spacing.x2)
            .groupedListRow()
        }
    }

    private var largestSection: some View {
        Section {
            ForEach(model.largest) { item in
                Button {
                    Task {
                        await library.refresh()
                        details = DetailsTarget(id: item.id)
                    }
                } label: {
                    HStack(spacing: Spacing.x3) {
                        ScanThumbnail(url: item.hasThumbnail ? item.bundle.thumbnailURL : nil, mode: item.manifest.mode)
                            .frame(width: LayoutMetrics.rowThumbnail, height: LayoutMetrics.rowThumbnail)
                            .background(.token(.bgSecondary))
                            .clipShape(.rect(cornerRadius: Radius.swatch * 2))
                        Text(verbatim: item.manifest.name)
                            .font(Typography.body)
                            .foregroundStyle(.token(.fgPrimary))
                            .lineLimit(2)
                        Spacer(minLength: Spacing.x2)
                        Text(verbatim: ScanFormat.bytes(item.usage.total))
                            .font(Typography.body)
                            .monospacedDigit()
                            .foregroundStyle(.token(.fgSecondary))
                    }
                    .accessibilityElement(children: .combine)
                }
                .groupedListRow()
            }
        } header: {
            ListSectionHeader(Text("Largest"))
        }
    }

    private var cacheSection: some View {
        Section {
            Button {
                confirmsCacheClearing = true
            } label: {
                Text("Clear cache · \(ScanFormat.bytes(model.cacheBytes))")
            }
            .buttonStyle(.secondary)
            .disabled(model.cacheBytes == 0 || model.isWorking)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }
}
