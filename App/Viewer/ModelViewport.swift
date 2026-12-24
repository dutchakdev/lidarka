import MeshCore
import RealityKit
import simd
import SwiftUI
import UIKit

/// The RealityKit content of the viewer or the editor: the model, its shadow, the lights and the
/// orbit camera's entity. The view adds `root` once; the model is swapped underneath.
@MainActor
final class ViewerScene {
    let root = Entity()
    private let cameraEntity = Entity()
    private let stage = Entity()
    private(set) var visual: ModelVisual?

    init() {
        root.name = "viewer"
        cameraEntity.name = "camera"
        cameraEntity.components.set(PerspectiveCameraComponent(near: 0.005, far: 100, fieldOfViewInDegrees: OrbitCamera.fieldOfViewDegrees))
        root.addChild(cameraEntity)
        root.addChild(stage)
    }

    /// Shows `visual` (replacing what was there) with lights and, for a solid model, its shadow.
    func show(_ visual: ModelVisual, shadow: Bool = true) async {
        for child in Array(stage.children) { child.removeFromParent() }
        self.visual = visual
        stage.addChild(visual.entity)
        stage.addChild(await SceneFactory.lightRig(for: visual.entity))
        if shadow, let plane = await SceneFactory.contactShadow(under: visual.bounds) {
            stage.addChild(plane)
        }
        fitClipping(to: visual.bounds)
    }

    /// Moves the shadow to the model's new floor (after an edit), and the clipping planes to its size.
    func updateShadow() async {
        guard let visual else { return }
        fitClipping(to: visual.bounds)
        stage.children.first { $0.name == "shadow" }?.removeFromParent()
        if let plane = await SceneFactory.contactShadow(under: visual.bounds) {
            stage.addChild(plane)
        }
    }

    func apply(_ pose: OrbitPose) {
        cameraEntity.transform = Transform(scale: .one, rotation: pose.rotation, translation: pose.eye)
    }

    /// Near and far planes around the model: small models stay sharp close up, rooms fit.
    private func fitClipping(to bounds: MeshCore.BoundingBox) {
        let radius = max(simd_length(bounds.size) / 2, 0.005)
        cameraEntity.components.set(PerspectiveCameraComponent(
            near: max(radius * 0.002, 0.0005), far: max(radius * 60, 10),
            fieldOfViewInDegrees: OrbitCamera.fieldOfViewDegrees))
    }
}

/// The 3D view: RealityKit with a virtual camera that `OrbitCamera` drives, under UIKit gestures
/// (one finger orbits, two fingers pan, pinch zooms, double tap focuses the point under the
/// finger, a tap goes to `onTap`). VoiceOver reads `accessibilitySummary` and can turn, zoom and reset.
struct ModelViewport: View {
    let scene: ViewerScene
    let camera: OrbitCamera
    let accessibilitySummary: Text
    /// The point on the model under a screen point, for the double tap; nil = reset the view.
    var hitTest: ((CGPoint) -> SIMD3<Float>?)?
    /// A single tap (view coordinates): the editor marks points with it. nil = taps do nothing.
    var onTap: ((CGPoint) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            RealityView { content in
                content.camera = .virtual
                content.add(scene.root)
            }
            .overlay {
                OrbitGestureView(camera: camera, onDoubleTap: { point in
                    if let target = hitTest?(point) {
                        camera.focus(on: target, animated: !reduceMotion)
                    } else {
                        camera.reset(animated: !reduceMotion)
                    }
                }, onTap: onTap)
            }
            .onAppear {
                camera.viewSize = proxy.size
                camera.apply = { [scene] pose in scene.apply(pose) }
                scene.apply(camera.pose)
            }
            .onChange(of: proxy.size) { _, size in
                camera.viewSize = size
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint(Text(ViewerL10n.viewportHint))
        .accessibilityAdjustableAction { direction in
            if direction == .increment {
                camera.turn(by: -.pi / 6)
            } else if direction == .decrement {
                camera.turn(by: .pi / 6)
            }
        }
        .accessibilityAction(named: Text(ViewerL10n.zoomIn)) { camera.zoomStep(in: true) }
        .accessibilityAction(named: Text(ViewerL10n.zoomOut)) { camera.zoomStep(in: false) }
        .accessibilityAction(named: Text(ViewerL10n.resetView)) { camera.reset(animated: false) }
    }
}

/// Transparent UIKit gestures over the 3D view. A touch stops the turntable.
private struct OrbitGestureView: UIViewRepresentable {
    let camera: OrbitCamera
    let onDoubleTap: (CGPoint) -> Void
    let onTap: ((CGPoint) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(camera: camera, onDoubleTap: onDoubleTap, onTap: onTap)
    }

    func makeUIView(context: Context) -> TouchView {
        let view = TouchView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        view.onTouchDown = { [camera] in camera.stopAnimation() }
        let coordinator = context.coordinator

        let orbit = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.orbit(_:)))
        orbit.maximumNumberOfTouches = 1
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.pan(_:)))
        pan.minimumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.pinch(_:)))
        let doubleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.doubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tap(_:)))
        tap.require(toFail: doubleTap)
        tap.isEnabled = onTap != nil
        coordinator.tapRecognizer = tap
        for recognizer in [orbit, pan, pinch, doubleTap, tap] as [UIGestureRecognizer] {
            recognizer.delegate = coordinator
            view.addGestureRecognizer(recognizer)
        }
        return view
    }

    func updateUIView(_ view: TouchView, context: Context) {
        context.coordinator.camera = camera
        context.coordinator.onDoubleTap = onDoubleTap
        context.coordinator.onTap = onTap
        context.coordinator.tapRecognizer?.isEnabled = onTap != nil
    }

    final class TouchView: UIView {
        var onTouchDown: (() -> Void)?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            onTouchDown?()
            super.touchesBegan(touches, with: event)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var camera: OrbitCamera
        var onDoubleTap: (CGPoint) -> Void
        var onTap: ((CGPoint) -> Void)?
        weak var tapRecognizer: UITapGestureRecognizer?
        private var lastScale: CGFloat = 1

        init(camera: OrbitCamera, onDoubleTap: @escaping (CGPoint) -> Void, onTap: ((CGPoint) -> Void)?) {
            self.camera = camera
            self.onDoubleTap = onDoubleTap
            self.onTap = onTap
        }

        @objc func orbit(_ recognizer: UIPanGestureRecognizer) {
            let translation = recognizer.translation(in: recognizer.view)
            camera.orbit(by: CGSize(width: translation.x, height: translation.y))
            recognizer.setTranslation(.zero, in: recognizer.view)
        }

        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            let translation = recognizer.translation(in: recognizer.view)
            camera.pan(by: CGSize(width: translation.x, height: translation.y))
            recognizer.setTranslation(.zero, in: recognizer.view)
        }

        @objc func pinch(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .began:
                lastScale = 1
            case .changed:
                camera.zoom(by: recognizer.scale / lastScale)
                lastScale = recognizer.scale
            default:
                lastScale = 1
            }
        }

        @objc func doubleTap(_ recognizer: UITapGestureRecognizer) {
            onDoubleTap(recognizer.location(in: recognizer.view))
        }

        @objc func tap(_ recognizer: UITapGestureRecognizer) {
            onTap?(recognizer.location(in: recognizer.view))
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Pinch and the two-finger pan go together; the one-finger orbit stays alone.
            let together: (UIGestureRecognizer) -> Bool = {
                $0 is UIPinchGestureRecognizer || (($0 as? UIPanGestureRecognizer)?.minimumNumberOfTouches ?? 0) >= 2
            }
            return together(gestureRecognizer) && together(otherGestureRecognizer)
        }
    }
}
