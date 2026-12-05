import SwiftUI

/// The camera's main button, 80 pt (sheets 7, 11; S06, S09, S12).
public struct ShutterButton: View {
    public enum Phase: Hashable, Sendable {
        /// Ready: a ring with a disc.
        case idle
        /// Capturing: the disc becomes a stop square.
        case recording
        /// Busy: a spinner; taps are ignored.
        case processing
        /// Not available right now (no tracking, no permission).
        case disabled
    }

    let phase: Phase
    let action: () -> Void

    public init(_ phase: Phase, action: @escaping () -> Void) {
        self.phase = phase
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ShutterFace(phase: phase)
        }
        .buttonStyle(ShutterPressStyle())
        .disabled(phase == .processing || phase == .disabled)
        .accessibilityLabel(Text(label))
    }

    private var label: LocalizedStringResource {
        switch phase {
        case .idle, .disabled: L10n.startCapture
        case .recording: L10n.stopCapture
        case .processing: L10n.processingShort
        }
    }
}

private struct ShutterFace: View {
    let phase: ShutterButton.Phase

    @Environment(\.tokenTheme) private var theme

    private let size = ControlMetrics.shutter
    private let ring = ControlMetrics.ringStroke
    /// The gap between the ring and the disc.
    private var inset: CGFloat { ring + Spacing.x1 + 1 }

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(.token(phase == .disabled ? .fgTertiary : .fgPrimary), lineWidth: ring)
            switch phase {
            case .idle:
                Circle().fill(.token(.fgPrimary)).padding(inset)
            case .recording:
                RoundedRectangle(cornerRadius: Radius.swatch * 2)
                    .fill(.token(.fgPrimary))
                    .frame(width: size * 0.4, height: size * 0.4)
            case .processing:
                ProgressView()
                    .controlSize(.large)
                    .tint(Color(.fgPrimary, theme: theme))
            case .disabled:
                Circle().fill(.token(.fgTertiary)).padding(inset)
            }
        }
        .frame(width: size, height: size)
        .contentShape(.circle)
    }
}

private struct ShutterPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressScale(label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct PressScale: View {
    let label: ButtonStyleConfiguration.Label
    let isPressed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        label
            .scaleEffect(isPressed && !reduceMotion ? 0.94 : 1)
            .animation(reduceMotion ? nil : Motion.snappy, value: isPressed)
    }
}

#Preview {
    HStack(spacing: Spacing.x4) {
        ShutterButton(.idle) {}
        ShutterButton(.recording) {}
        ShutterButton(.processing) {}
        ShutterButton(.disabled) {}
    }
    .padding(Spacing.x4)
    .background(.token(.bgCapture))
    .captureTheme()
}
