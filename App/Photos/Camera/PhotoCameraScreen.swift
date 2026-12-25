import LidarkaUI
import ScanCore
import SwiftUI

/// The photo camera, full screen over «3D із фото»: the permission, then the camera. Follows the capture
/// screens of the design (sheets 7, 8): X · hint · «?», counters, the shutter in the middle. Its own: the
/// strip of photo slots and the dial of three heights round the shutter.
struct PhotoCameraFlow: View {
    let photos: PhotoImportModel
    let environment: PhotoCameraEnvironment
    let onClose: () -> Void

    @State private var access: CameraAccess
    @State private var isRequesting = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    init(photos: PhotoImportModel, environment: PhotoCameraEnvironment, onClose: @escaping () -> Void) {
        self.photos = photos
        self.environment = environment
        self.onClose = onClose
        _access = State(initialValue: environment.camera.status())
    }

    var body: some View {
        Group {
            switch access {
            case .authorized:
                PhotoCameraScreen(photos: photos, environment: environment, onClose: onClose)
            case .denied:
                InterruptState(.cameraDenied, action: openSettings, secondaryAction: onClose, onClose: onClose)
            default:
                CapturePermissionView(isRequesting: isRequesting, onContinue: request, onClose: onClose)
            }
        }
        .captureTheme()
        .statusBarHidden()
        .onChange(of: scenePhase) { _, phase in
            // Back from Settings with the camera allowed.
            if phase == .active { access = environment.camera.status() }
        }
    }

    private func request() {
        guard !isRequesting else { return }
        isRequesting = true
        Task {
            access = await environment.camera.request() ? .authorized : .denied
            isRequesting = false
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}

/// Owns the camera's model, the device monitors and the idle timer.
private struct PhotoCameraScreen: View {
    let photos: PhotoImportModel
    let environment: PhotoCameraEnvironment
    let onClose: () -> Void

    @State private var model: PhotoCameraModel?
    @State private var monitors: CaptureMonitors?
    @State private var hasNoCamera = false
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppSettings.Key.autoCapture) private var autoCapture = AppSettings.Default.autoCapture
    @AppStorage(AppSettings.Key.shotHaptics) private var shotHaptics = AppSettings.Default.shotHaptics
    @AppStorage private var zoom: Double?

    init(photos: PhotoImportModel, environment: PhotoCameraEnvironment, onClose: @escaping () -> Void) {
        self.photos = photos
        self.environment = environment
        self.onClose = onClose
        _zoom = AppStorage(AppSettings.Key.photoLens(photos.subject))
    }

    var body: some View {
        ZStack {
            Rectangle().fill(.token(.bgCapture)).ignoresSafeArea()
            if let model {
                PhotoCameraStage(model: model, onClose: onClose)
                    .onChange(of: model.lens) { _, lens in zoom = lens?.zoom }
            } else if hasNoCamera {
                InterruptState(.cameraBusy, action: start, onClose: onClose)
            }
        }
        .onAppear(perform: start)
        .onDisappear {
            model?.close()
            monitors?.stop()
            IdleTimerGuard.shared.release(.capture)
        }
        .onChange(of: scenePhase) { _, phase in model?.scenePhaseChanged(phase) }
    }

    private func start() {
        if let model { return model.open() }
        guard let driver = environment.makeDriver() else {
            hasNoCamera = true
            return
        }
        let model = PhotoCameraModel(
            photos: photos, driver: driver, isAutomatic: autoCapture, shotHaptics: shotHaptics,
            startsAtLastPhoto: environment.startsAtLastPhoto, zoom: zoom, announce: environment.announce)
        self.model = model
        model.open()
        IdleTimerGuard.shared.hold(.capture)
        guard environment.monitorsDevice else { return }
        let monitors = CaptureMonitors(libraryRoot: FileManager.default.temporaryDirectory)
        monitors.start(reportingTo: model)
        self.monitors = monitors
    }
}

// MARK: - The camera

struct PhotoCameraStage: View {
    let model: PhotoCameraModel
    let onClose: () -> Void

    @State private var showsTips = false
    @State private var opened: OpenedPhoto?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A taken photo on screen, by its number.
    private struct OpenedPhoto: Identifiable {
        let photo: PhotoIntake.Photo
        let number: Int
        var id: String { photo.id }
    }

    var body: some View {
        ZStack {
            VStack(spacing: Spacing.x3) {
                topBar
                picture
                PhotoSlotStrip(model: model) { opened = OpenedPhoto(photo: $0, number: $1) }
                controls
            }
            .padding(.vertical, Spacing.x2)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            if let cover {
                cover.transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Motion.standard, value: model.pauseScreen)
        .sensoryFeedback(trigger: model.haptic) { _, event in event?.haptic.sensoryFeedback }
        .accessibilityAction(.magicTap) { model.press() }
        .sheet(isPresented: $showsTips) {
            CaptureTipsSheet(tips: Self.tips, onDone: { showsTips = false })
        }
        .sheet(item: $opened) { opened in
            PhotoShotSheet(photo: opened.photo, number: opened.number) {
                model.delete(opened.photo)
                self.opened = nil
            } onKeep: {
                self.opened = nil
            }
        }
        .onChange(of: showsTips || opened != nil) { _, isCovered in model.setCovered(isCovered) }
    }

    static let tips = [
        CaptureTipsSheet.Tip(
            id: 1, symbol: "figure.walk.circle", title: PhotosL10n.cameraTipAroundTitle, message: PhotosL10n.cameraTipAroundMessage),
        CaptureTipsSheet.Tip(
            id: 2, symbol: "arrow.up.and.down.circle", title: PhotosL10n.cameraTipHeightsTitle,
            message: PhotosL10n.cameraTipHeightsMessage),
        CaptureTipsSheet.Tip(
            id: 5, symbol: "camera.aperture", title: PhotosL10n.cameraTipLensTitle, message: PhotosL10n.cameraTipLensMessage),
        CaptureTipsSheet.Tip(
            id: 3, symbol: "building.2", title: PhotosL10n.cameraTipPlaceTitle, message: PhotosL10n.cameraTipPlaceMessage),
        CaptureTipsSheet.Tip(
            id: 4, symbol: "ruler", title: PhotosL10n.cameraTipSizeTitle, message: PhotosL10n.cameraTipSizeMessage),
    ]

    // MARK: Top

    private var topBar: some View {
        HStack(alignment: .top, spacing: Spacing.x3) {
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(.circleIcon)
                .accessibilityLabel(Text(CaptureL10n.close))
            Spacer(minLength: 0)
            hint
            Spacer(minLength: 0)
            Button { showsTips = true } label: { Image(systemName: "questionmark") }
                .buttonStyle(.circleIcon)
                .accessibilityLabel(Text(CaptureL10n.tips))
        }
        .padding(.horizontal, Spacing.screenMargin)
    }

    private var hint: some View {
        ZStack {
            if model.hasFailedShot {
                FeedbackChip(.warning, title: Text(PhotosL10n.shotFailed), systemImage: "exclamationmark.triangle")
            } else {
                FeedbackChip(
                    model.hint.chipKind,
                    title: Text(PhotosL10n.hint(model.hint, for: model.guide.subject, isAutomatic: model.isAutomatic)),
                    systemImage: model.hint.symbol)
                    .id(model.hint)
                    .transition(.opacity)
            }
        }
        .minimumScaleFactor(0.75)
        .animation(reduceMotion ? nil : Motion.snappy, value: model.hint)
    }

    // MARK: The picture

    /// The whole frame, as the photo will be: 3:4, or 4:3 on an iPad on its side.
    private var picture: some View {
        GeometryReader { space in
            let isWide = space.size.width > space.size.height * 1.2
            ZStack {
                Rectangle().fill(.token(.bgSecondary))
                model.driver.preview()
                if let ghost = model.ghost {
                    PhotoImage(url: ghost.url, maxPixelSide: 1_200, isFitted: true)
                        .opacity(0.4)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
                // The shutter, seen.
                Rectangle().fill(.black)
                    .opacity(model.isShooting && !reduceMotion ? 0.5 : 0)
                    .animation(.linear(duration: 0.12), value: model.isShooting)
                if model.phase == .starting {
                    ProgressView().controlSize(.large).tint(Color(.fgPrimary, theme: .capture))
                        .accessibilityLabel(Text(CaptureL10n.preparingCamera))
                }
            }
            .overlay { PhotoDirection(hint: model.hint) }
            .overlay(alignment: .top) { counters }
            .overlay(alignment: .bottom) {
                VStack(spacing: Spacing.x2) {
                    banner
                    PhotoLensRow(model: model)
                }
                .padding(Spacing.x3)
            }
            .aspectRatio(isWide ? 4 / 3 : 3 / 4, contentMode: .fit)
            .clipShape(.rect(cornerRadius: Radius.card, style: .continuous))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(reduceMotion ? nil : Motion.standard, value: model.ghost)
    }

    private var counters: some View {
        HStack {
            if model.guide.subject == .object {
                let level = String(localized: PhotosL10n.level(model.level + 1, of: PhotoGuide.levels.count))
                HUDCounter(.text(level, accessibilityLabel: level))
            }
            Spacer(minLength: Spacing.x2)
            let count = String(localized: PhotosL10n.count(model.guide.count))
            HUDCounter(.text(count, accessibilityLabel: count))
        }
        .padding(Spacing.x3)
    }

    /// One at a time, as in the capture: disk, battery, heat.
    @ViewBuilder
    private var banner: some View {
        if case .low(let free) = model.storage {
            banner(.lowStorage(freeBytes: free), action: nil)
        } else if let percent = model.lowBatteryPercent {
            banner(.lowBattery(percent: percent), action: model.guide.count > 0 ? onClose : nil)
        } else if model.showsThermalBanner {
            banner(.thermalSerious, action: model.dismissThermalBanner)
        }
    }

    private func banner(_ kind: InterruptKind, action: (() -> Void)?) -> some View {
        Banner(
            .warning, title: Text(kind.title), message: Text(kind.message), systemImage: kind.systemImage,
            actionTitle: action == nil ? nil : kind.actionTitle.map { Text($0) }, action: action)
            .frame(maxWidth: LayoutMetrics.readableWidth)
    }

    // MARK: Controls

    private var controls: some View {
        HStack {
            Button { model.setAutomatic(!model.isAutomatic) } label: {
                Text(model.isAutomatic ? CaptureL10n.auto : CaptureL10n.manual)
            }
            .buttonStyle(CaptureRoundButtonStyle())
            .accessibilityLabel(Text(CaptureL10n.automaticShots))
            .accessibilityValue(Text(model.isAutomatic ? CaptureL10n.auto : CaptureL10n.manual))
            .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                PhotoDial(guide: model.guide, slot: model.slot, turn: model.turn)
                ShutterButton(model.canShoot ? .idle : .disabled, action: model.press)
                    .accessibilityLabel(Text(CaptureL10n.takeShot))
            }
            Button(action: onClose) { Text(PhotosL10n.done) }
                .buttonStyle(CaptureCapsuleButtonStyle())
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: LayoutMetrics.readableWidth)
        .padding(.horizontal, Spacing.screenMargin)
    }

    // MARK: What covers the camera

    private var cover: AnyView? {
        if model.phase == .failed {
            return AnyView(InterruptState(.cameraBusy, action: model.retry, onClose: onClose))
        }
        switch model.pauseScreen {
        case .overheated: return AnyView(InterruptState(.thermalCritical, onClose: onClose))
        case .cameraBusy: return AnyView(InterruptState(.cameraBusy, action: model.retry, onClose: onClose))
        case .storageFull:
            return AnyView(InterruptState(
                systemImage: "folder", tint: .stateWarning, title: Text(CaptureL10n.storageFullTitle),
                message: Text(CaptureL10n.storageFullMessage(model.guide.count)), actionTitle: Text(PhotosL10n.done),
                action: onClose, onClose: onClose))
        default: return nil
        }
    }
}

extension PhotoHint {
    var chipKind: FeedbackChip.Kind {
        switch self {
        case .tooDark, .tooFast, .goBack, .tooPlain, .aim, .full: .warning
        default: .info
        }
    }

    var symbol: String {
        switch self {
        case .start: "viewfinder"
        case .anchor: "figure.stand"
        case .tooDark: "sun.max"
        case .tooFast: "gauge.with.dots.needle.33percent"
        case .higher: "arrow.up"
        case .lower: "arrow.down"
        case .right: "arrow.right"
        case .left: "arrow.left"
        case .aim: "dot.viewfinder"
        case .closer: "plus.magnifyingglass"
        case .farther: "minus.magnifyingglass"
        case .hold: "camera.viewfinder"
        case .moveOn: "arrow.left.arrow.right"
        case .goBack: "arrow.uturn.backward"
        case .tooPlain: "square.dashed"
        case .complete, .full: "checkmark.circle"
        }
    }

    /// The side of the picture the way on is at.
    var edge: Alignment? {
        switch self {
        case .higher: .top
        case .lower: .bottom
        case .right: .trailing
        case .left: .leading
        default: nil
        }
    }
}

/// The way on, large at the picture's edge: readable while looking at the thing.
private struct PhotoDirection: View {
    let hint: PhotoHint

    var body: some View {
        if let edge = hint.edge {
            Image(systemName: hint.symbol)
                .font(Typography.title2)
                .foregroundStyle(.token(.fgPrimary))
                .frame(width: CaptureRoundButtonStyle.diameter, height: CaptureRoundButtonStyle.diameter)
                .captureGlass(in: Circle())
                .padding(Spacing.x3)
                // Clear of the counters.
                .padding(.top, edge == .top ? ControlMetrics.touchTarget : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - The lenses

/// The phone's cameras in a row over the picture, as Camera has them: «0,5 · 1 · 2× · 4».
private struct PhotoLensRow: View {
    let model: PhotoCameraModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if model.lenses.count > 1 {
            VStack(spacing: Spacing.x2) {
                if model.losesSize {
                    Text(PhotosL10n.lensLosesSize)
                        .font(Typography.footnoteEmphasized)
                        .foregroundStyle(.token(.fgPrimary))
                        .padding(.horizontal, Spacing.x3)
                        .padding(.vertical, Spacing.x1)
                        .captureGlass(in: Capsule())
                        .transition(.opacity)
                }
                HStack(spacing: 0) {
                    ForEach(model.lenses) { button($0) }
                }
                .padding(.horizontal, Spacing.x1)
                .captureGlass(in: Capsule())
            }
            .animation(reduceMotion ? nil : Motion.snappy, value: model.lens)
        }
    }

    private func button(_ lens: PhotoLens) -> some View {
        let isCurrent = lens == model.lens
        let zoom = lens.zoom.formatted(.number.precision(.fractionLength(0...1)))
        return Button { model.use(lens) } label: {
            Text(verbatim: isCurrent ? "\(zoom)×" : zoom)
                .font(isCurrent ? Typography.subheadlineEmphasized : Typography.footnoteEmphasized)
                .monospacedDigit()
                .foregroundStyle(.token(.fgPrimary))
                .frame(minWidth: ControlMetrics.touchTarget, minHeight: ControlMetrics.touchTarget)
                .background {
                    if isCurrent { Circle().fill(.token(.bgSecondary)).padding(Spacing.x1) }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(PhotosL10n.lens(zoom)))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

// MARK: - The slots

/// The slots of the current height in a row: a taken one shows its photo, an empty one its number, the one
/// the phone is at has a bright frame.
private struct PhotoSlotStrip: View {
    static let slotSize = CGSize(width: 45, height: 60)

    let model: PhotoCameraModel
    let onOpen: (PhotoIntake.Photo, Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let slots = model.guide.slots(in: model.level)
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                LazyHStack(spacing: Spacing.x2) {
                    ForEach(Array(slots.enumerated()), id: \.element) { index, slot in
                        tile(slot, number: index + 1)
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
            }
            .scrollIndicators(.hidden)
            .onChange(of: model.slot, initial: true) { _, slot in
                guard let slot else { return }
                withAnimation(reduceMotion ? nil : Motion.standard) { scroll.scrollTo(slot, anchor: .center) }
            }
        }
        .frame(height: Self.slotSize.height)
    }

    @ViewBuilder
    private func tile(_ slot: PhotoGuide.Slot, number: Int) -> some View {
        let isCurrent = slot == model.slot
        let shape = RoundedRectangle(cornerRadius: Radius.swatch * 3, style: .continuous)
        if let photo = model.photo(in: slot) {
            Button { onOpen(photo, number) } label: {
                PhotoImage(url: photo.url, maxPixelSide: 240)
                    .frame(width: Self.slotSize.width, height: Self.slotSize.height)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(.token(isCurrent ? .fgPrimary : .strokeSubtle), lineWidth: isCurrent ? 2 : 1) }
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(PhotosL10n.photo(number)))
        } else {
            Text(verbatim: "\(number)")
                .font(Typography.footnoteEmphasized)
                .monospacedDigit()
                .foregroundStyle(.token(isCurrent ? .fgPrimary : .fgTertiary))
                .frame(width: Self.slotSize.width, height: Self.slotSize.height)
                .overlay {
                    shape.strokeBorder(
                        .token(isCurrent ? .fgPrimary : .fgTertiary),
                        style: StrokeStyle(lineWidth: isCurrent ? 2 : 1, dash: isCurrent ? [] : [4, 3]))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(PhotosL10n.emptySlot(number)))
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
        }
    }
}

/// The three heights as rings of slots round the shutter, seen from above: the lowest outside. The person is
/// at the bottom and the rings turn under them. For a place, one ring that fills up to the recommended count.
struct PhotoDial: View {
    nonisolated static let side = 124.0
    nonisolated private static let line = 5.0
    nonisolated private static let step = 8.0

    let guide: PhotoGuide
    let slot: PhotoGuide.Slot?
    /// Degrees from place 0.
    let turn: Double

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            func arc(_ level: Int, from: Double, to: Double) -> Path {
                Path {
                    $0.addArc(
                        center: centre, radius: (Self.side - Self.line) / 2 - Double(level) * Self.step,
                        startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
                }
            }
            func draw(_ path: Path, _ token: ColorToken, cap: CGLineCap = .butt) {
                context.stroke(path, with: .color(Color(token, theme: .capture)), style: StrokeStyle(lineWidth: Self.line, lineCap: cap))
            }
            guard guide.subject == .object else {
                draw(arc(0, from: 0, to: 360), .bgSecondary)
                if guide.progress > 0 { draw(arc(0, from: -90, to: -90 + 360 * guide.progress), .fgPrimary, cap: .round) }
                return
            }
            for (level, ring) in PhotoGuide.levels.enumerated() {
                let gap = 4.0 * (1 + 0.2 * Double(level))
                for place in 0..<ring.count {
                    let at = PhotoGuide.Slot(level: level, place: place)
                    // Walking to the right goes round against the clock, seen from above.
                    let middle = 90 - (Double(place) * ring.step - turn)
                    let path = arc(level, from: middle - ring.step / 2 + gap / 2, to: middle + ring.step / 2 - gap / 2)
                    let isTaken = guide.photos[at] != nil
                    draw(path, isTaken ? .fgPrimary : at == slot ? .fgSecondary : .bgSecondary)
                }
            }
            // Where the person stands.
            let foot = CGPoint(x: centre.x, y: centre.y + Self.side / 2 + 3)
            context.fill(
                Path { path in
                    path.move(to: foot)
                    path.addLine(to: CGPoint(x: foot.x - 5, y: foot.y + 7))
                    path.addLine(to: CGPoint(x: foot.x + 5, y: foot.y + 7))
                    path.closeSubpath()
                },
                with: .color(Color(.fgPrimary, theme: .capture)))
        }
        .frame(width: Self.side + 20, height: Self.side + 20)
        .accessibilityElement()
        .accessibilityLabel(Text(PhotosL10n.count(guide.count)))
        .accessibilityValue(Text(guide.progress.formatted(.percent.precision(.fractionLength(0)))))
    }
}

// MARK: - A photo

/// A taken photo, large: keep it, or take that slot again.
private struct PhotoShotSheet: View {
    let photo: PhotoIntake.Photo
    let number: Int
    let onRetake: () -> Void
    let onKeep: () -> Void

    var body: some View {
        VStack(spacing: Spacing.x4) {
            Text(PhotosL10n.photo(number))
                .font(Typography.headline)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityAddTraits(.isHeader)
            PhotoImage(url: photo.url, maxPixelSide: 1_600, isFitted: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(true)
            VStack(spacing: Spacing.x1) {
                Button(action: onKeep) { Text(PhotosL10n.keepPhoto) }
                    .buttonStyle(.primary)
                Button(role: .destructive, action: onRetake) { Text(PhotosL10n.retake) }
                    .buttonStyle(.text)
            }
            .frame(maxWidth: LayoutMetrics.readableWidth)
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.x6)
        .padding(.bottom, Spacing.x2)
        .background(.token(.bgPrimary))
        .captureTheme()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// A photo from its file, decoded no larger than it is shown.
struct PhotoImage: View {
    let url: URL
    let maxPixelSide: Int
    /// The whole photo; otherwise it fills its frame.
    var isFitted = false

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if !isFitted { Rectangle().fill(.token(.bgSecondary)) }
            if let image {
                if isFitted {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
                }
            }
        }
        .task(id: url) {
            let (url, side) = (url, maxPixelSide)
            let decoded = await Task.detached(priority: .userInitiated) {
                (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap { ImageCoding.cgImage(from: $0, maxPixelSide: side) }
                    .map { UIImage(cgImage: $0) }
            }.value
            image = decoded
        }
    }
}
