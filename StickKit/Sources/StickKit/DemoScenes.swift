import simd

/// Hand-posed scenes for the renderer spike. These go away once poses come from animation files.
public struct DemoScene: Sendable, Identifiable {
    public var id: String { scene.name }
    public var scene: StickScene
    public var camera: OrbitCamera
}

public enum DemoScenes {
    public static var all: [DemoScene] { [standing, deadlift, seatedPress] }

    public static let standingPose = Pose.symmetric([
        .head: [0, 1.62, 0.01],
        .neck: [0, 1.46, 0],
        .chest: [0, 1.30, 0],
        .pelvis: [0, 0.99, 0],
        .shoulderL: [0.19, 1.40, 0],
        .elbowL: [0.25, 1.13, -0.02],
        .wristL: [0.27, 0.87, 0.03],
        .hipL: [0.10, 0.93, 0],
        .kneeL: [0.115, 0.50, 0.03],
        .ankleL: [0.125, 0.08, 0],
        .toeL: [0.14, 0.04, 0.13],
    ])

    public static var standing: DemoScene {
        DemoScene(scene: StickScene(name: "Standing", shapes: Stickman.shapes(for: standingPose)),
                  camera: OrbitCamera(distance: 4.2))
    }

    /// Top of a deadlift: standing tall, bar hanging at the hips.
    public static var deadlift: DemoScene {
        var pose = standingPose
        pose[.elbowL] = [0.215, 1.13, 0.03]
        pose[.elbowR] = [-0.215, 1.13, 0.03]
        pose[.wristL] = [0.225, 0.865, 0.075]
        pose[.wristR] = [-0.225, 0.865, 0.075]
        let shapes = Stickman.shapes(for: pose) + Equipment.barbell(center: [0, 0.865, 0.075])
        return DemoScene(scene: StickScene(name: "Deadlift", shapes: shapes),
                         camera: OrbitCamera(yaw: 0.75, distance: 5.0))
    }

    /// Bottom of a seated dumbbell shoulder press on an upright bench.
    public static var seatedPress: DemoScene {
        let pose = Pose.symmetric([
            .head: [0, 1.22, -0.05],
            .neck: [0, 1.08, -0.07],
            .chest: [0, 0.92, -0.08],
            .pelvis: [0, 0.61, -0.06],
            .shoulderL: [0.19, 1.02, -0.08],
            .elbowL: [0.45, 0.97, -0.05],
            .wristL: [0.46, 1.22, -0.02],
            .hipL: [0.10, 0.55, -0.02],
            .kneeL: [0.13, 0.55, 0.41],
            .ankleL: [0.14, 0.12, 0.46],
            .toeL: [0.15, 0.05, 0.58],
        ])
        let shapes = Stickman.shapes(for: pose)
            + Equipment.uprightBench()
            + Equipment.dumbbell(center: pose[.wristL])
            + Equipment.dumbbell(center: pose[.wristR])
        return DemoScene(scene: StickScene(name: "Seated press", shapes: shapes, focus: [0, 0.7, 0]),
                         camera: OrbitCamera(target: [0, 0.7, 0], yaw: 0.65, pitch: 0.25, distance: 4.0))
    }
}
