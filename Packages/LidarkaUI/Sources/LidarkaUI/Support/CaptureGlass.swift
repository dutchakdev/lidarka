import SwiftUI

extension View {
    /// The backing of a floating control over the camera: Liquid Glass tinted towards the capture
    /// surface, or a solid capture `bg.elevated` under Reduce Transparency (brief §10.4). Screens use
    /// it for their own floating panels over the camera (mode card, pass choices); never glass on glass.
    public func captureGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(CaptureGlass(shape: shape, interactive: interactive))
    }
}

private struct CaptureGlass<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(.bgElevated, theme: .capture), in: shape)
        } else {
            content.glassEffect(glass, in: shape)
        }
    }

    private var glass: Glass {
        // The tint keeps white text readable over a bright scene.
        let tinted = Glass.regular.tint(Color(.bgElevated, theme: .capture).opacity(0.5))
        return interactive ? tinted.interactive() : tinted
    }
}
