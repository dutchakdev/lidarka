import SwiftUI

/// The gallery's sections; the render tests draw each one in light, dark and capture, at the default
/// size and at AX5. Sample content is the design's own Ukrainian copy, verbatim.
public enum GallerySection: String, CaseIterable, Identifiable, Sendable {
    case colors, typography, buttons, scanButton, filterChips, scanCards, banners, emptyState
    case interruptRows, interruptFullScreen, storageMeter, progressStages, deviceCapabilities
    case accuracyBadge, pillPicker, captureHUD, progressRing, shutterButton, groupedList
    case viewerControls

    public var id: Self { self }

    public var title: String {
        switch self {
        case .colors: "Colour tokens"
        case .typography: "Typography"
        case .buttons: "Buttons"
        case .scanButton: "ScanButton"
        case .filterChips: "FilterChipBar"
        case .scanCards: "ScanCard · StatusBadge · SkeletonCard"
        case .banners: "Banner"
        case .emptyState: "EmptyState"
        case .interruptRows: "InterruptState · row"
        case .interruptFullScreen: "InterruptState · full screen"
        case .storageMeter: "StorageMeter"
        case .progressStages: "ProgressStages"
        case .deviceCapabilities: "DeviceCapabilityRow"
        case .accuracyBadge: "AccuracyBadge"
        case .pillPicker: "PillPicker"
        case .captureHUD: "FeedbackChip · HUDCounter"
        case .progressRing: "ProgressRing"
        case .shutterButton: "ShutterButton"
        case .groupedList: "Grouped list"
        case .viewerControls: "ActionBar · AxisBadge · ChoiceChips · PresetCard"
        }
    }
}

/// One gallery section: a header and its samples.
public struct GallerySectionView: View {
    let section: GallerySection

    public init(_ section: GallerySection) {
        self.section = section
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            Text(verbatim: section.title)
                .font(Typography.title3)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, Spacing.screenMargin)
            content
                .padding(.horizontal, section == .filterChips ? 0 : Spacing.screenMargin)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .colors: ColorSwatches()
        case .typography: TypographySamples()
        case .buttons: ButtonSamples()
        case .scanButton: ScanButtonSamples()
        case .filterChips: FilterChipSamples()
        case .scanCards: ScanCardSamples()
        case .banners: BannerSamples()
        case .emptyState: EmptyStateSamples()
        case .interruptRows: InterruptRowSamples()
        case .interruptFullScreen: InterruptFullScreenSamples()
        case .storageMeter: StorageMeterSamples()
        case .progressStages: ProgressStagesSamples()
        case .deviceCapabilities: DeviceCapabilitySamples()
        case .accuracyBadge: AccuracyBadgeSamples()
        case .pillPicker: PillPickerSamples()
        case .captureHUD: CaptureHUDSamples()
        case .progressRing: ProgressRingSamples()
        case .shutterButton: ShutterButtonSamples()
        case .groupedList: GroupedListSamples()
        case .viewerControls: ViewerControlSamples()
        }
    }
}

// MARK: - Layout helpers

/// A dark stage standing in for the camera: capture-only components are shown on it whatever the
/// gallery's theme.
private struct CaptureStage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(Spacing.x4)
            .frame(maxWidth: .infinity)
            .background(.token(.bgCapture), in: .rect(cornerRadius: Radius.card))
            .captureTheme()
    }
}

/// A `bg.elevated` group with separators, like a list section.
private struct ElevatedGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, Spacing.x4)
            .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
    }
}

private struct Separator: View {
    var body: some View {
        Rectangle().fill(.token(.separator)).frame(height: 1)
    }
}

private struct Caption: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(verbatim: text)
            .font(Typography.caption)
            .foregroundStyle(.token(.fgSecondary))
    }
}

// MARK: - Sections

private struct ColorSwatches: View {
    @Environment(\.tokenTheme) private var theme

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: Spacing.x3, verticalSpacing: Spacing.x2) {
            ForEach(ColorToken.allCases, id: \.self) { token in
                GridRow {
                    RoundedRectangle(cornerRadius: Radius.swatch * 2)
                        .fill(.token(token))
                        .overlay(RoundedRectangle(cornerRadius: Radius.swatch * 2).strokeBorder(.token(.strokeSubtle)))
                        .frame(width: Spacing.x10, height: Spacing.x8)
                    Text(verbatim: token.rawValue)
                        .font(Typography.monoFootnote)
                        .foregroundStyle(.token(.fgPrimary))
                    Text(verbatim: token.value(in: theme).hex)
                        .font(Typography.monoFootnote)
                        .foregroundStyle(.token(.fgSecondary))
                }
            }
        }
    }
}

private struct TypographySamples: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x2) {
            Text(verbatim: "Скани").font(Typography.largeTitle)
            Text(verbatim: "Зроби перший скан").font(Typography.title3)
            Text(verbatim: "Керамічна ваза").font(Typography.headline)
            Text(verbatim: "Постав предмет на стіл і обійди його по колу.").font(Typography.body)
            Text(verbatim: "Сьогодні 14:32 · 2,1 ГБ").font(Typography.subheadline).monospacedDigit()
            Text(verbatim: "Обробляється 42 %").font(Typography.footnoteEmphasized).monospacedDigit()
            Text(verbatim: "Повний список і пояснення — у Налаштуваннях.").font(Typography.caption)
            Text(verbatim: "248 316 · 1.2.0 · USDZ").font(Typography.mono)
        }
        .foregroundStyle(.token(.fgPrimary))
    }
}

private struct ButtonSamples: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            Button {} label: { Text(verbatim: "Далі") }.buttonStyle(.primary)
            Button {} label: { Text(verbatim: "Далі") }.buttonStyle(.primary(isLoading: true)).disabled(true)
            Button {} label: { Text(verbatim: "Продовжити після охолодження") }.buttonStyle(.primary).disabled(true)
            Button {} label: { Text(verbatim: "Завершити прохід") }.buttonStyle(.secondary)
            HStack(spacing: Spacing.x2) {
                Button {} label: { Text(verbatim: "Звільнити") }.buttonStyle(.secondary(size: .compact))
                Button {} label: { Text(verbatim: "Почати") }.buttonStyle(.primary(size: .compact))
                Button {} label: { Text(verbatim: "Скасувати") }.buttonStyle(.secondary(size: .compact)).disabled(true)
            }
            Button {} label: { Text(verbatim: "Скасувати зйомку") }.buttonStyle(.destructive)
            Button {} label: { Text(verbatim: "До бібліотеки") }.buttonStyle(.text)
            HStack(spacing: Spacing.x3) {
                Button {} label: { Image(systemName: "chevron.left") }.buttonStyle(.circleIcon)
                Button {} label: { Image(systemName: "sun.max") }.buttonStyle(.circleIcon)
                Button {} label: { Image(systemName: "ellipsis") }.buttonStyle(.circleIcon).disabled(true)
            }
            Caption("Over the camera: glass circle icons, white primary")
            CaptureStage {
                VStack(spacing: Spacing.x3) {
                    HStack {
                        Button {} label: { Image(systemName: "xmark") }.buttonStyle(.circleIcon)
                        Spacer()
                        Button {} label: { Image(systemName: "questionmark") }.buttonStyle(.circleIcon)
                    }
                    Button {} label: { Label { Text(verbatim: "Продовжити") } icon: { Image(systemName: "play") } }
                        .buttonStyle(.primary)
                    Button {} label: { Text(verbatim: "Завершити прохід") }.buttonStyle(.secondary)
                    Button {} label: { Text(verbatim: "Скасувати зйомку") }.buttonStyle(.destructive)
                }
            }
        }
    }
}

private struct ScanButtonSamples: View {
    var body: some View {
        HStack(spacing: Spacing.x3) {
            ScanButton {}
            ScanButton(.importModels) {}
        }
        .padding(.vertical, Spacing.x2)
    }
}

private struct FilterChipSamples: View {
    @State private var selection = 0

    var body: some View {
        FilterChipBar(selection: $selection, chips: [
            FilterChip(id: 0, title: Text(verbatim: "Усі"), count: 24),
            FilterChip(id: 1, title: Text(verbatim: "Об'єкти"), count: 12),
            FilterChip(id: 2, title: Text(verbatim: "Великі")),
            FilterChip(id: 3, title: Text(verbatim: "Ділянки")),
            FilterChip(id: 4, title: Text(verbatim: "Приміщення")),
        ])
    }
}

private struct ScanCardSamples: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x4) {
            Grid(horizontalSpacing: Spacing.gridGap, verticalSpacing: Spacing.gridGap) {
                GridRow {
                    ScanCard(title: Text(verbatim: "Голова, етюд"), meta: Text(verbatim: "Сьогодні 14:32 · 2,1 ГБ"),
                             status: .processing(percent: 42), progress: 0.42) {
                        LidarDotsIllustration().padding(Spacing.x4)
                    }
                    ScanCard(title: Text(verbatim: "Керамічна ваза"), meta: Text(verbatim: "18 лист · 86 МБ"),
                             status: .maximumOnMac)
                }
                GridRow {
                    ScanCard(title: Text(verbatim: "Кросівок"), meta: Text(verbatim: "9 лист · 1,4 ГБ"), status: .rawOnly)
                    ScanCard(title: Text(verbatim: "Чашка"), meta: Text(verbatim: "2 лист · 640 МБ"), status: .failed)
                }
                GridRow {
                    ScanCard(title: Text(verbatim: "Лампа"), meta: Text(verbatim: "USDZ · 12 МБ"), status: .demo)
                    ScanCard(title: Text(verbatim: "chair_oak.glb"), meta: Text(verbatim: "GLB · 7,2 МБ"), status: .imported)
                }
                GridRow {
                    SkeletonCard()
                    SkeletonCard()
                }
            }
            Caption("StatusBadge, every status")
            VStack(alignment: .leading, spacing: Spacing.x2) {
                ForEach(StatusBadge.samples, id: \.self) { StatusBadge($0) }
            }
            .padding(Spacing.x3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.token(.bgSecondary), in: .rect(cornerRadius: Radius.card))
        }
    }
}

private struct BannerSamples: View {
    var body: some View {
        VStack(spacing: Spacing.x3) {
            Banner(.info, title: Text(verbatim: "Відновили обробку"),
                   message: Text(verbatim: "«Голова, етюд» продовжується з 42 %"),
                   systemImage: "arrow.counterclockwise", actionTitle: Text(verbatim: "OK")) {}
            Banner(.warning, title: Text(verbatim: "Вільно 1,8 ГБ"), message: Text(verbatim: "Сирі дані займають 9,4 ГБ"),
                   actionTitle: Text(verbatim: "Звільнити")) {}
            Banner(.danger, title: Text(verbatim: "Формат не підтримується"),
                   message: Text(verbatim: "model.fbx — відкрий у USDZ, OBJ (+ZIP), GLB, PLY, STL або .scan."),
                   actionTitle: Text(verbatim: "Зрозуміло")) {}
            Banner(.success, title: Text(verbatim: "Збережено у Files"))
            Caption("Dismissible: the library's support prompt")
            Banner(.info, title: Text(verbatim: "Подобається Lidarka? Підтримайте проєкт"), systemImage: "heart",
                   actionTitle: Text(verbatim: "Детальніше"), action: {}, onClose: {})
            Caption("Over the camera: the serious thermal banner")
            CaptureStage {
                Banner(.warning, title: Text(InterruptKind.thermalSerious.title),
                       message: Text(InterruptKind.thermalSerious.message),
                       systemImage: InterruptKind.thermalSerious.systemImage)
            }
        }
    }
}

private struct EmptyStateSamples: View {
    var body: some View {
        EmptyState(
            title: Text(verbatim: "Зроби перший скан"),
            message: Text(verbatim: "Постав предмет на стіл і обійди його по колу. Близько 5 хвилин.")
        ) {
            ScanButton {}
        }
        .padding(.vertical, Spacing.x4)
    }
}

private struct InterruptRowSamples: View {
    var body: some View {
        ElevatedGroup {
            ForEach(Array(InterruptKind.catalog.enumerated()), id: \.offset) { index, kind in
                InterruptState(kind, style: .row) {}
                if index < InterruptKind.catalog.count - 1 { Separator() }
            }
        }
    }
}

private struct InterruptFullScreenSamples: View {
    /// Roughly a phone screen, so the layout reads as it will on S29.
    private let screenHeight: CGFloat = 560

    var body: some View {
        VStack(spacing: Spacing.x4) {
            ForEach([InterruptKind.cameraDenied, .cameraBusy, .thermalCritical], id: \.self) { kind in
                InterruptState(kind, action: {}, secondaryAction: {}, onClose: {})
                    .frame(minHeight: screenHeight)
                    .clipShape(.rect(cornerRadius: Radius.panel))
            }
        }
    }
}

private struct StorageMeterSamples: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x4) {
            StorageMeter(segments: [
                .init(.models, bytes: 2_800_000_000),
                .init(.rawData, bytes: 8_800_000_000),
                .init(.cache, bytes: 1_000_000_000),
            ], capacity: 16_000_000_000)
            Separator()
            StorageMeter(segments: [
                .init(.models, bytes: 86_000_000, label: Text(verbatim: "Модель")),
                .init(.rawData, bytes: 1_100_000_000),
            ], legend: .inline)
        }
        .padding(Spacing.x4)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
    }
}

private struct ProgressStagesSamples: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x6) {
            ProgressStages(stage: .frames, progress: 0.8)
            ProgressStages(stage: .reconstruction, progress: 0.42, remaining: .seconds(170))
            ProgressStages(stage: .saving, progress: 0.95, remaining: .seconds(20))
        }
        .padding(Spacing.x4)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
    }
}

private struct DeviceCapabilitySamples: View {
    var body: some View {
        ElevatedGroup {
            DeviceCapabilityRow(title: Text(verbatim: "Об'єкт"), systemImage: "cube", status: .available)
            Separator()
            DeviceCapabilityRow(title: Text(verbatim: "Швидкий LiDAR"), systemImage: "dot.radiowaves.left.and.right",
                                status: .available)
            Separator()
            DeviceCapabilityRow(title: Text(verbatim: "Максимум на Mac"), systemImage: "laptopcomputer", status: .partial,
                                explanation: Text(verbatim: "Потрібен Mac з Apple silicon поруч"))
            Separator()
            DeviceCapabilityRow(title: Text(verbatim: "Приміщення"), systemImage: "house", status: .unavailable,
                                explanation: Text(verbatim: "Потрібен LiDAR"))
        }
    }
}

private struct AccuracyBadgeSamples: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x2) {
            AccuracyBadge(millimeters: 2, method: .lidarAndMac) {}
            AccuracyBadge(millimeters: 1.5, method: .calibration) {}
            AccuracyBadge(millimeters: 5, method: .lidar)
            AccuracyBadge(millimeters: 4, method: .lidarAgreement) {}
        }
        .padding(Spacing.x4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
    }
}

private struct PillPickerSamples: View {
    @State private var mode = 0
    @State private var view = 0
    @State private var quality = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            PillPicker(selection: $mode, options: [
                .init(0, title: Text(verbatim: "План")), .init(1, title: Text(verbatim: "3D")),
            ])
            CaptureStage {
                VStack(spacing: Spacing.x3) {
                    PillPicker(selection: $quality, options: [
                        .init(0, title: Text(verbatim: "Авто")), .init(1, title: Text(verbatim: "Ручна")),
                    ])
                    PillPicker(selection: $view, options: [
                        .init(0, title: Text(verbatim: "Текстура")), .init(1, title: Text(verbatim: "Глина")),
                        .init(2, title: Text(verbatim: "Сітка")), .init(3, title: Text(verbatim: "Точність")),
                    ])
                }
            }
        }
    }
}

private struct CaptureHUDSamples: View {
    var body: some View {
        CaptureStage {
            VStack(spacing: Spacing.x3) {
                FeedbackChip(.warning, title: Text(verbatim: "Повільніше"), systemImage: "gauge.with.dots.needle.33percent")
                FeedbackChip(.warning, title: Text(verbatim: "Понад 2 м — краще Швидкий LiDAR"),
                             systemImage: "dot.radiowaves.left.and.right")
                FeedbackChip(.info, title: Text(verbatim: "Підлаштуй рамку"), systemImage: "cube")
                FeedbackChip(.blocking, title: Text(verbatim: "Повернись туди, де зупинився"), systemImage: "xmark.circle")
                HStack {
                    HUDCounter(.pass(current: 1, total: 3))
                    Spacer(minLength: Spacing.x2)
                    HUDCounter(.frames(captured: 84, target: 200))
                }
                HUDCounter(.elapsed(seconds: 32))
            }
        }
    }
}

private struct ProgressRingSamples: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            HStack(spacing: Spacing.x6) {
                ProgressRing(0.64)
                ProgressRing(0.3, diameter: ControlMetrics.progressRingSmall, label: Text(verbatim: "2"))
            }
            CaptureStage {
                HStack(spacing: Spacing.x6) {
                    ProgressRing(0)
                    ProgressRing(0.64)
                    ProgressRing(1)
                }
            }
        }
    }
}

private struct ShutterButtonSamples: View {
    var body: some View {
        CaptureStage {
            Grid(horizontalSpacing: Spacing.x4, verticalSpacing: Spacing.x2) {
                GridRow {
                    ShutterButton(.idle) {}
                    ShutterButton(.recording) {}
                }
                GridRow {
                    Caption("idle")
                    Caption("recording")
                }
                GridRow {
                    ShutterButton(.processing) {}
                    ShutterButton(.disabled) {}
                }
                GridRow {
                    Caption("processing")
                    Caption("disabled")
                }
            }
        }
    }
}

private struct GroupedListSamples: View {
    @State private var autoCapture = true
    @State private var haptics = false
    /// A List needs a bounded height inside the gallery's scroll view.
    private let listHeight: CGFloat = 320

    var body: some View {
        List {
            Section {
                Toggle(isOn: $autoCapture) { Text(verbatim: "Автозйомка") }.groupedListRow()
                Toggle(isOn: $haptics) { Text(verbatim: "Гаптика кадрів") }.groupedListRow()
            } header: {
                ListSectionHeader(Text(verbatim: "Сканування"))
            }
            Section {
                LabeledContent { Text(verbatim: "На пристрої") } label: { Text(verbatim: "Якість") }.groupedListRow()
                LabeledContent { Text(verbatim: "12,6 ГБ").monospacedDigit() } label: {
                    Label { Text(verbatim: "Сховище") } icon: { Image(systemName: "folder") }
                }
                .groupedListRow()
            } header: {
                ListSectionHeader(Text(verbatim: "Обробка та експорт"))
            }
        }
        .groupedListStyle()
        .frame(height: listHeight)
        .clipShape(.rect(cornerRadius: Radius.card))
    }
}

#Preview {
    ScrollView {
        GallerySectionView(.scanCards)
    }
}

private struct ViewerControlSamples: View {
    @State private var format = "usdz"
    @State private var texture = "2k"
    @State private var axis = "y"

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            CaptureStage {
                VStack(spacing: Spacing.x3) {
                    ActionBar([
                        ActionBarItem(id: "edit", title: Text(verbatim: "Редагувати"), systemImage: "crop") {},
                        ActionBarItem(id: "ar", title: Text(verbatim: "AR"), systemImage: "arkit") {},
                        ActionBarItem(
                            id: "export", title: Text(verbatim: "Експорт"), systemImage: "square.and.arrow.up",
                            isProminent: true) {},
                    ])
                    ActionBar([
                        ActionBarItem(id: "crop", title: Text(verbatim: "Обрізати"), systemImage: "crop", isSelected: true) {},
                        ActionBarItem(id: "floor", title: Text(verbatim: "Підлога"), systemImage: "square.bottomhalf.filled") {},
                        ActionBarItem(id: "scale", title: Text(verbatim: "Масштаб"), systemImage: "arrow.up.left.and.arrow.down.right") {},
                    ])
                    HStack(spacing: Spacing.x4) {
                        ForEach(ModelAxis.allCases) { axis in
                            HStack(spacing: Spacing.x1) {
                                AxisBadge(axis, filled: true)
                                AxisBadge(axis)
                            }
                        }
                    }
                    Text(verbatim: "14,4 × 14,4 × 24,6 см")
                        .font(Typography.subheadlineEmphasized)
                        .foregroundStyle(.token(.fgPrimary))
                        .padding(Spacing.x3)
                        .glassPanel(in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
                }
            }
            ChoiceChips(selection: $format, chips: ["usdz", "glb", "obj", "stl", "3mf", "ply"].map {
                ChoiceChip($0, title: Text(verbatim: $0.uppercased()), isEnabled: $0 != "stl")
            }, monospaced: true)
            ChoiceChips(selection: $texture, chips: [
                ChoiceChip("1k", title: Text(verbatim: "1K")), ChoiceChip("2k", title: Text(verbatim: "2K")),
                ChoiceChip("4k", title: Text(verbatim: "4K")), ChoiceChip("original", title: Text(verbatim: "Ориг.")),
            ])
            ChoiceChips(selection: $axis, chips: [ChoiceChip("y", title: Text(verbatim: "Y")), ChoiceChip("z", title: Text(verbatim: "Z"))])
            HStack(spacing: Spacing.x3) {
                PresetCard(title: Text(verbatim: "3D-друк"), detail: Text(verbatim: "3MF · STL"), systemImage: "printer", isSelected: false) {}
                PresetCard(title: Text(verbatim: "AR і сайти"), detail: Text(verbatim: "USDZ + GLB"), systemImage: "arkit", isSelected: true) {}
            }
            PresetCard(
                title: Text(verbatim: "Сирі дані"), detail: Text(verbatim: "Кадри + пози · COLMAP, Nerfstudio"),
                systemImage: "doc.text", isSelected: false, style: .row) {}
            PresetCard(
                title: Text(verbatim: "Сирі дані"), detail: Text(verbatim: "Сирих даних немає"), systemImage: "doc.text",
                isSelected: false, style: .row) {}
                .disabled(true)
            ProgressBar(value: 0.68)
        }
    }
}
