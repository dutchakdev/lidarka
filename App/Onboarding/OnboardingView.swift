import LidarkaUI
import ScanCore
import SwiftUI

/// S02 · three cards before the first library (sheet 1, F1): what Lidarka scans, what it promises,
/// what this device can do. Swipe or «Далі»; «Пропустити» on the first two; «Почати» on the last.
/// Shown once (`AppSettings.Key.onboardingDone`), again from Settings.
struct OnboardingView: View {
    let probe: DeviceProbe
    let onFinish: () -> Void

    @State private var page: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let pageCount = 3

    /// `startPage`: the card shown first (0-based); the screenshot mode opens each card directly.
    init(probe: DeviceProbe, startPage: Int = 0, onFinish: @escaping () -> Void) {
        self.probe = probe
        self.onFinish = onFinish
        _page = State(initialValue: min(max(startPage, 0), Self.pageCount - 1))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if page < Self.pageCount - 1 {
                    Button {
                        onFinish()
                    } label: {
                        Text("Skip")
                    }
                    .buttonStyle(.text)
                }
            }
            .frame(minHeight: ControlMetrics.touchTarget)
            .padding(.horizontal, Spacing.x2)

            TabView(selection: $page) {
                WelcomeCard().tag(0)
                PromiseCard().tag(1)
                DeviceCard(probe: probe).tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: Spacing.x4) {
                ProgressRing(
                    Double(page + 1) / Double(Self.pageCount), diameter: ControlMetrics.progressRingSmall,
                    label: Text(verbatim: ""))
                    .accessibilityHidden(true)
                Button {
                    next()
                } label: {
                    page < Self.pageCount - 1 ? Text("Next") : Text("Start")
                }
                .buttonStyle(.primary)
                .accessibilityValue(Text("Page \(page + 1) of \(Self.pageCount)"))
            }
            .padding(.horizontal, Spacing.screenMarginWide)
            .padding(.vertical, Spacing.x4)
        }
        .frame(maxWidth: LayoutMetrics.readableWidth)
        .frame(maxWidth: .infinity)
        .background(.token(.bgPrimary))
    }

    private func next() {
        guard page < Self.pageCount - 1 else {
            onFinish()
            return
        }
        withAnimation(reduceMotion ? nil : Motion.standard) {
            page += 1
        }
    }
}

/// A card's scrolling frame: content at the top, room for AX5 text.
private struct CardScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.x6) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.screenMarginWide)
            .padding(.vertical, Spacing.x6)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// Card 1 «Скануй що завгодно». The rooms line waits for room capture (`ReleaseScope.roomMode`).
private struct WelcomeCard: View {
    var body: some View {
        CardScroll {
            LidarDotsIllustration()
                .frame(maxWidth: ControlMetrics.illustration * 1.5)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.x8)
            Text("Scan anything")
                .font(Typography.title2)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Spacing.x3) {
                point(Text("Objects from your desk, for printing and AR"), systemImage: CaptureMode.object.symbol)
                point(Text("Large objects and surfaces"), systemImage: CaptureMode.quickLidar.symbol)
                if let rooms = ScopedText.onboardingRooms() {
                    point(Text(rooms), systemImage: CaptureMode.room.symbol)
                }
            }
        }
    }

    private func point(_ text: Text, systemImage: String) -> some View {
        Label {
            text.foregroundStyle(.token(.fgPrimary))
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.token(.fgPrimary))
        }
        .font(Typography.body)
    }
}

/// Card 2 «Твоє — назавжди». Every promise is true with the voluntary supporter purchase too: every
/// core feature stays free (supporters' early access, such as AI cleanup, isn't one). The last row was «Відкритий код · Apache-2.0»; the code is source-available
/// (PolyForm Perimeter), so it says «Код на GitHub» with no licence note.
private struct PromiseCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        CardScroll {
            VStack(alignment: .leading, spacing: Spacing.x2) {
                Text("Yours, for good")
                    .font(Typography.title2)
                    .foregroundStyle(.token(.fgPrimary))
                    .accessibilityAddTraits(.isHeader)
                Text("Every core feature works without paying, and Lidarka collects nothing.")
                    .font(Typography.subheadline)
                    .foregroundStyle(.token(.fgSecondary))
            }
            VStack(spacing: 0) {
                promise(Text("Free"), note: Text("no subscriptions"))
                promise(Text("No account"), note: Text("no sign-in"))
                promise(Text("No ads"), note: Text("ever"))
                promise(Text("On device"), note: Text("frames never go to a cloud"))
                promise(Text("Source on GitHub"), note: nil)
            }
        }
    }

    private func promise(_ title: Text, note: Text?) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.x1))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.x3))
        return VStack(spacing: 0) {
            Rectangle()
                .fill(.token(.separator))
                .frame(height: 1)
            layout {
                title
                    .font(Typography.title2)
                    .foregroundStyle(.token(.fgPrimary))
                if !typeSize.isAccessibilitySize { Spacer(minLength: Spacing.x2) }
                if let note {
                    note
                        .font(Typography.caption)
                        .foregroundStyle(.token(.fgSecondary))
                }
            }
            .padding(.vertical, Spacing.x4)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Card 3 «Твій пристрій»: what this device does, honestly: only the modes and tools of this release.
private struct DeviceCard: View {
    let probe: DeviceProbe

    var body: some View {
        CardScroll {
            VStack(alignment: .leading, spacing: Spacing.x2) {
                Text("Your device")
                    .font(Typography.title2)
                    .foregroundStyle(.token(.fgPrimary))
                    .accessibilityAddTraits(.isHeader)
                Text(probe.deviceSummary)
                    .font(Typography.subheadline)
                    .foregroundStyle(.token(.fgSecondary))
            }
            DeviceCapabilityList(probe: probe)
                .padding(.horizontal, Spacing.x4)
                .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
            Text("The full list with explanations is in Settings.")
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgSecondary))
        }
    }
}

/// The capability rows of card 3 and of Settings › Можливості пристрою: the modes of this release
/// (`ReleaseScope.listedModes`), then the Mac row once the Mac app ships.
struct DeviceCapabilityList: View {
    let probe: DeviceProbe
    var scope: ReleaseScope = .current

    var body: some View {
        let modes = scope.listedModes
        let macRow = ScopedText.macRow(in: scope)
        VStack(spacing: 0) {
            ForEach(modes, id: \.self) { mode in
                let availability = probe.capabilities.availability(of: mode, in: scope)
                DeviceCapabilityRow(
                    title: Text(mode.title), systemImage: mode.symbol, status: availability.rowStatus,
                    explanation: availability.explanation)
                if mode != modes.last || macRow != nil {
                    Rectangle()
                        .fill(.token(.separator))
                        .frame(height: 1)
                }
            }
            if let macRow {
                DeviceCapabilityRow(
                    title: Text(macRow.title), systemImage: "laptopcomputer", status: .unavailable,
                    explanation: Text(macRow.explanation))
            }
        }
    }
}

extension DeviceProbe {
    /// «iPhone · LiDAR є», «iPad · без LiDAR».
    var deviceSummary: LocalizedStringResource {
        let family = model.hasPrefix("iPad") ? "iPad" : "iPhone"
        return capabilities.hasLiDAR ? "\(family) · LiDAR available" : "\(family) · no LiDAR"
    }
}
