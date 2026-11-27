import MetalKit
import simd
import QuartzCore
import SwiftUI

/// MTKView that draws a scene and lets the user orbit it.
/// Drag to rotate, pinch (or scroll on Mac) to zoom. It spins slowly when left alone.
@MainActor
public final class StickMTKView: MTKView {
    public var stickScene: StickScene {
        didSet {
            if stickScene.name != oldValue.name { camera.target = stickScene.focus }
        }
    }
    public var camera: OrbitCamera
    /// Line width in points.
    public var outlinePoints: Float = 1.5
    /// Radians per second while idle; 0 turns it off.
    public var idleSpin: Float = 0.35
    /// When set, this is played in a loop and `stickScene.shapes` is ignored.
    public var animation: StickAnimation?
    /// 1 = real time, 0 = paused.
    public var playbackSpeed: Float = 1
    public var backdrop: Backdrop = .stage
    public var highlight: MuscleHighlight = .none
    /// Seconds into the loop.
    public private(set) var playhead: Double = 0

    private let renderer: StickRenderer?
    private var lastInteraction: CFTimeInterval = 0
    private var lastFrame: CFTimeInterval = CACurrentMediaTime()

    public init(scene: StickScene, animation: StickAnimation? = nil, camera: OrbitCamera? = nil) {
        let renderer = StickRenderer.shared
        self.renderer = renderer
        self.stickScene = scene
        self.animation = animation
        self.camera = camera ?? OrbitCamera(target: scene.focus)
        super.init(frame: .zero, device: renderer?.device)
        colorPixelFormat = StickRenderer.colorFormat
        depthStencilPixelFormat = StickRenderer.depthFormat
        sampleCount = renderer?.sampleCount ?? 1
        preferredFramesPerSecond = 60
        installGestures()
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var screenScale: Float {
        #if os(iOS)
        Float(contentScaleFactor)
        #else
        Float(window?.backingScaleFactor ?? 2)
        #endif
    }

    private func noteInteraction() {
        lastInteraction = CACurrentMediaTime()
    }

    public override func draw(_ rect: CGRect) {
        let now = CACurrentMediaTime()
        let dt = Float(min(now - lastFrame, 0.1))
        lastFrame = now
        // Turn slowly while left alone. After a drag, wait a few seconds, then ease back into the turn
        // so it never jerks.
        if idleSpin != 0 {
            let idle = Float(now - lastInteraction)
            let ease = simd_smoothstep(3.5, 5.5, idle)
            camera.yaw += idleSpin * dt * ease
        }
        var scene = stickScene
        if let animation {
            playhead = (playhead + Double(dt * playbackSpeed)).truncatingRemainder(dividingBy: Double(animation.duration))
            let frame = animation.scene(named: scene.name, at: playhead)
            scene.shapes = frame.shapes
            scene.pose = frame.pose
            scene.grips = frame.grips
            scene.flatHands = frame.flatHands
        }

        guard
            let renderer,
            let pass = currentRenderPassDescriptor,
            let drawable = currentDrawable,
            let commands = renderer.commandQueue.makeCommandBuffer(),
            let encoder = commands.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        renderer.encode(scene, camera: camera, drawableSize: drawableSize,
                        outlinePixels: outlinePoints * screenScale, backdrop: backdrop,
                        highlight: highlight, into: encoder)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    #if os(iOS)
    /// Camera to return to on double tap.
    public var homeCamera: OrbitCamera?

    private func installGestures() {
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:))))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:))))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    /// Only start orbiting on a mostly-sideways drag, so the view can sit in a scroll view
    /// without swallowing vertical scrolling. Once started, the drag tilts too.
    public override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        if let pan = gesture as? UIPanGestureRecognizer {
            let v = pan.velocity(in: self)
            return abs(v.x) > abs(v.y)
        }
        return super.gestureRecognizerShouldBegin(gesture)
    }

    @objc private func handleDoubleTap() {
        guard let homeCamera else { return }
        camera = homeCamera
        noteInteraction()
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let t = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        camera.orbit(dx: Float(t.x), dy: Float(t.y))
        noteInteraction()
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        camera.zoom(by: Float(1 / gesture.scale))
        gesture.scale = 1
        noteInteraction()
    }
    #else
    private func installGestures() {}

    public override var acceptsFirstResponder: Bool { true }

    public override func mouseDragged(with event: NSEvent) {
        camera.orbit(dx: Float(event.deltaX), dy: Float(event.deltaY))
        noteInteraction()
    }

    public override func scrollWheel(with event: NSEvent) {
        camera.zoom(by: 1 - Float(event.scrollingDeltaY) * 0.01)
        noteInteraction()
    }

    public override func magnify(with event: NSEvent) {
        camera.zoom(by: 1 - Float(event.magnification))
        noteInteraction()
    }
    #endif
}

/// SwiftUI wrapper. Shows either a still scene or a looping animation.
public struct StickView {
    public var scene: StickScene
    public var animation: StickAnimation?
    public var camera: OrbitCamera?
    public var outlinePoints: Float
    public var idleSpin: Float
    public var playbackSpeed: Float
    public var backdrop: Backdrop = .stage
    public var highlight: MuscleHighlight = .none

    public init(scene: StickScene, camera: OrbitCamera? = nil, outlinePoints: Float = 1.5, idleSpin: Float = 0.35) {
        self.scene = scene
        self.animation = nil
        self.camera = camera
        self.outlinePoints = outlinePoints
        self.idleSpin = idleSpin
        self.playbackSpeed = 1
    }

    /// `name` identifies the exercise; changing it re-aims the camera.
    public init(animation: StickAnimation, name: String, camera: OrbitCamera? = nil, outlinePoints: Float = 1.5,
                idleSpin: Float = 0.35, playbackSpeed: Float = 1, backdrop: Backdrop = .stage,
                highlight: MuscleHighlight = .none) {
        self.backdrop = backdrop
        self.highlight = highlight
        self.scene = StickScene(name: name, shapes: [], focus: animation.focus)
        self.animation = animation
        self.camera = camera
        self.outlinePoints = outlinePoints
        self.idleSpin = idleSpin
        self.playbackSpeed = playbackSpeed
    }

    @MainActor private func make() -> StickMTKView {
        let view = StickMTKView(scene: scene, animation: animation, camera: camera)
        #if os(iOS)
        view.homeCamera = camera
        #endif
        update(view)
        return view
    }

    @MainActor private func update(_ view: StickMTKView) {
        let changed = view.stickScene.name != scene.name
        view.stickScene = scene
        view.animation = animation
        if changed, let camera {
            view.camera = camera
            #if os(iOS)
            view.homeCamera = camera
            #endif
        }
        view.outlinePoints = outlinePoints
        view.idleSpin = idleSpin
        view.playbackSpeed = playbackSpeed
        view.backdrop = backdrop
        view.highlight = highlight
    }
}

#if os(iOS)
extension StickView: UIViewRepresentable {
    public func makeUIView(context: Context) -> StickMTKView { make() }
    public func updateUIView(_ view: StickMTKView, context: Context) { update(view) }
}
#else
extension StickView: NSViewRepresentable {
    public func makeNSView(context: Context) -> StickMTKView { make() }
    public func updateNSView(_ view: StickMTKView, context: Context) { update(view) }
}
#endif
