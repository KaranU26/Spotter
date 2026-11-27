// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StickKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "StickKit", targets: ["StickKit"]),
    ],
    targets: [
        // Renderer, .stk format, player and SwiftUI view. Ships inside the iOS app.
        .target(name: "StickKit", resources: [.copy("Resources/athlete.body")]),
        // Exercise definitions, IK and body proportions. Mac-side only, never shipped.
        .target(name: "StickAuthoring", dependencies: ["StickKit"]),
        // Writes .stk files from the definitions in StickAuthoring.
        .executableTarget(name: "stick-bake", dependencies: ["StickKit", "StickAuthoring"]),
        // Mac window that live-reloads definitions as you edit them.
        .executableTarget(name: "StickPreview", dependencies: ["StickKit", "StickAuthoring"]),
        // Headless renderer: contact sheet of every baked exercise, optional frame sequences.
        .executableTarget(name: "stick-snapshot", dependencies: ["StickKit", "StickAuthoring"]),
        // One square frame with a free camera, for the app icon and marketing art.
        .executableTarget(name: "stick-icon", dependencies: ["StickKit", "StickAuthoring"]),
        // Builds Resources/athlete.body (the skinned athlete) from MakeHuman's CC0 assets.
        .executableTarget(name: "stick-body", dependencies: ["StickKit"]),
        .testTarget(name: "StickKitTests", dependencies: ["StickKit", "StickAuthoring"]),
    ]
)
