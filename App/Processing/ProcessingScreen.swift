import LidarkaUI
import ScanCore
import SwiftUI
import UIKit

/// S15 · Обробка (sheet 12): the running job with its stages, percent, time left and «Скасувати»;
/// the queue behind it (or why it waits); failed jobs with a person's reason and a way forward;
/// an honest line about the background. «На Mac замість цього» / «Спробувати на Mac» stay hidden
/// until the Mac companion exists.
struct ProcessingScreen: View {
    /// «Доснімати»: a new capture of the object.
    let onCapture: () -> Void

    @Environment(LibraryModel.self) private var library
    @Environment(ProcessingRunner.self) private var runner
    @Environment(\.deviceProbe) private var probe
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .headline) private var thumbnailSide = LayoutMetrics.rowThumbnail

    @State private var announcements = ProgressAnnouncements()
    @State private var failure: ScanEditFailure?
    @State private var showsFailure = false

    var body: some View {
        let failed = failedItems
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.x3) {
                if runner.queue.isEmpty, failed.isEmpty {
                    EmptyState(
                        title: Text("Nothing is processing"),
                        message: Text("Scans you send to processing show up here."))
                        .padding(.top, Spacing.x8)
                }
                ForEach(runner.queue, id: \.self) { id in
                    if let item = library.item(id) {
                        if id == runner.running {
                            runningCard(item)
                        } else {
                            queuedCard(item)
                        }
                    }
                }
                ForEach(failed) { item in
                    failedCard(item)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.x2)
            .frame(maxWidth: LayoutMetrics.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .background(.token(.bgPrimary))
        .navigationTitle(Text("Processing"))
        .safeAreaInset(edge: .bottom) {
            if runner.isWorking {
                backgroundBanner
                    .padding(.horizontal, Spacing.screenMargin)
                    .frame(maxWidth: LayoutMetrics.readableWidth)
                    .padding(.bottom, Spacing.x2)
            }
        }
        .onChange(of: runner.running) {
            announcements = ProgressAnnouncements()
        }
        .onChange(of: runner.progress) { _, progress in
            announce(progress)
        }
        .alert(Text("Couldn't change the scan"), isPresented: $showsFailure, presenting: failure) { _ in
            Button(role: .cancel) {} label: { Text("OK") }
        } message: { failure in
            failure.message
        }
    }

    /// Scans whose processing failed (capture failures are the library's).
    private var failedItems: [LibraryScan] {
        library.items.filter { $0.manifest.status == .failed && ProcessingFailureCode(failure: $0.manifest.failure) != nil }
    }

    // MARK: Cards

    private func runningCard(_ item: LibraryScan) -> some View {
        card {
            header(item) {
                if let fraction = runner.resumed[item.id] {
                    Text("Resumed from \(ProcessingText.percent(Int((fraction * 100).rounded(.down))))")
                } else if runner.progress == nil || runner.progress?.fraction == 0 {
                    Text("Starting…")
                }
            }
            if let progress = runner.progress {
                ProgressStages(
                    stage: progress.stage.uiStage, progress: Double(progress.percent) / 100,
                    remaining: ProcessingText.etaDuration(progress.remaining))
            }
            Button {
                Task { await runner.cancel(item.id) }
            } label: {
                Text("Cancel")
            }
            .buttonStyle(.secondary(size: .compact))
            .accessibilityHint(Text("Raw data stays; you can process the scan later."))
        }
    }

    private func queuedCard(_ item: LibraryScan) -> some View {
        let isNext = runner.position(of: item.id) == 1
        return card {
            header(item) {
                if isNext, let hold = runner.hold {
                    Text(hold.title)
                } else if let position = runner.position(of: item.id) {
                    Text("#\(position) in queue")
                }
            }
            if isNext, let hold = runner.hold {
                Text(hold.message)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
                if hold == .lowPower {
                    Button {
                        runner.allowLowPower()
                    } label: {
                        Text("Continue anyway")
                    }
                    .buttonStyle(.secondary(size: .compact))
                }
            }
        }
        .contextMenu {
            Button(role: .destructive) {
                Task { await runner.cancel(item.id) }
            } label: {
                Label { Text("Remove from queue") } icon: { Image(systemName: "xmark") }
            }
        }
        .accessibilityAction(named: Text("Remove from queue")) {
            Task { await runner.cancel(item.id) }
        }
    }

    private func failedCard(_ item: LibraryScan) -> some View {
        let code = ProcessingFailureCode(failure: item.manifest.failure) ?? .reconstructionFailed
        return card {
            HStack(alignment: .top, spacing: Spacing.x3) {
                thumbnail(item)
                VStack(alignment: .leading, spacing: Spacing.x1) {
                    Label {
                        Text(verbatim: item.manifest.name)
                            .font(Typography.headline)
                            .foregroundStyle(.token(.fgPrimary))
                    } icon: {
                        Image(systemName: "xmark.circle")
                            .foregroundStyle(.token(.stateDanger))
                            .accessibilityLabel(Text("Error"))
                    }
                    Text(code.reason(for: item.manifest.mode))
                        .font(Typography.subheadline)
                        .foregroundStyle(.token(.fgSecondary))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            actions {
                if code.needsMoreShots, item.manifest.mode != .photos, probe.canScan {
                    Button(action: onCapture) { Text("Add more shots") }
                        .buttonStyle(.primary(size: .compact))
                }
                if code.canRetry, item.canReprocess {
                    Button {
                        retry(item)
                    } label: {
                        Text("Try again")
                    }
                    .buttonStyle(.secondary(size: .compact))
                }
            }
            if item.hasRawData {
                Text("Raw data is saved — nothing is lost.")
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }
        }
    }

    // MARK: Parts

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            content()
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
    }

    private func header<Subtitle: View>(_ item: LibraryScan, @ViewBuilder subtitle: () -> Subtitle) -> some View {
        HStack(alignment: .center, spacing: Spacing.x3) {
            thumbnail(item)
            VStack(alignment: .leading, spacing: Spacing.x1) {
                Text(verbatim: item.manifest.name)
                    .font(Typography.headline)
                    .foregroundStyle(.token(.fgPrimary))
                subtitle()
                    .font(Typography.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.token(.fgSecondary))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func thumbnail(_ item: LibraryScan) -> some View {
        ScanThumbnail(url: item.hasThumbnail ? item.bundle.thumbnailURL : nil, mode: item.manifest.mode)
            .frame(width: thumbnailSide, height: thumbnailSide)
            .background(.token(.bgSecondary))
            .clipShape(.rect(cornerRadius: Radius.thumbnail))
    }

    /// Side by side; stacked at accessibility sizes so the labels never truncate.
    private func actions<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.x2))
            : AnyLayout(HStackLayout(spacing: Spacing.x2))
        return layout { buttons() }
    }

    /// Sheet 12's line, said as it is on this device: background GPU or not.
    private var backgroundBanner: some View {
        let text: Text = switch runner.backgroundCapability {
        case .gpu where UIDevice.current.userInterfaceIdiom == .pad:
            Text("Processing continues in the background — progress on the Lock Screen.")
        case .gpu:
            Text("Processing continues in the background — progress on the Dynamic Island and the Lock Screen.")
        case .cpuOnly:
            Text("Keep Lidarka open for the fastest result. If you leave, processing may pause and picks up where it stopped.")
        case .unavailable:
            Text("Processing runs while Lidarka is open. If you leave, it picks up where it stopped.")
        }
        return Banner(.info, title: text, systemImage: "bolt")
    }

    // MARK: Actions

    private func retry(_ item: LibraryScan) {
        Task {
            do {
                try await library.reprocess(item.id)
            } catch {
                failure = ScanEditFailure(error)
                showsFailure = true
            }
        }
    }

    /// Stage changes and 25 / 50 / 75 % for VoiceOver, never every percent.
    private func announce(_ progress: ProcessingProgress?) {
        guard let progress, UIAccessibility.isVoiceOverRunning,
              let announcement = announcements.next(for: progress, at: .now)
        else { return }
        switch announcement {
        case .stage(let stage, let percent):
            Announcer.post(String(localized: stage.uiStage.title) + ", " + ProcessingText.percent(percent))
        case .milestone(let percent):
            Announcer.post(ProcessingText.percent(percent))
        }
    }
}

/// The library toolbar's queue ring (sheet 3): how many scans are in processing, the running
/// one's progress. Opens S15.
struct ProcessingToolbarButton: View {
    let runner: ProcessingRunner
    let action: () -> Void

    var body: some View {
        let count = runner.queue.count
        Button(action: action) {
            ProgressRing(runner.currentFraction, diameter: ControlMetrics.progressRingSmall, label: Text(verbatim: "\(count)"))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("Processing queue"))
        .accessibilityValue(Text("\(count) scans"))
    }
}
