import CoreGraphics
import Foundation
@testable import StickKit
import Testing

@Suite("Render policy")
struct RenderPolicyTests {
    @Test func modeCoversAllCombinations() {
        #expect(RenderPolicy.mode(visible: false, moving: false) == .paused)
        #expect(RenderPolicy.mode(visible: false, moving: true) == .paused)
        #expect(RenderPolicy.mode(visible: true, moving: false) == .onDemand)
        #expect(RenderPolicy.mode(visible: true, moving: true) == .continuous)
    }

    @Test func framesPerSecondDropsInLowPower() {
        #expect(RenderPolicy.framesPerSecond(lowPower: true) == 30)
        #expect(RenderPolicy.framesPerSecond(lowPower: false) == 120)
    }

    @MainActor
    @Test func snapshotAsyncMatchesSynchronousSnapshot() async throws {
        guard let renderer = StickRenderer.shared else {
            print("Metal unavailable; skipping snapshotAsync parity test")
            return
        }
        let scene = StickScene(name: "test", shapes: [], focus: [0, 1, 0])
        let camera = OrbitCamera(target: scene.focus)
        let sync = try renderer.snapshot(scene, camera: camera, width: 64, height: 48, outlinePixels: 2)
        let async = try await renderer.snapshotAsync(scene, camera: camera, width: 64, height: 48, outlinePixels: 2)
        #expect(async.width == 64)
        #expect(async.height == 48)
        let a = sync.dataProvider?.data as Data?
        let b = async.dataProvider?.data as Data?
        #expect(a != nil)
        #expect(a == b)
    }
}

@Suite("Playhead wrapping")
struct PlayheadWrappingTests {
    @Test func wrappedFoldsIntoTheLoop() {
        #expect(StickMTKView.wrapped(0, duration: 2) == 0)
        #expect(StickMTKView.wrapped(1.25, duration: 2) == 1.25)
        #expect(StickMTKView.wrapped(2, duration: 2) == 0)
        #expect(StickMTKView.wrapped(5.5, duration: 2) == 1.5)
        #expect(StickMTKView.wrapped(-0.5, duration: 2) == 1.5)
        #expect(StickMTKView.wrapped(-2, duration: 2) == 0)
        #expect(StickMTKView.wrapped(3, duration: 0) == 0)
        #expect(StickMTKView.wrapped(3, duration: -1) == 0)
    }
}
