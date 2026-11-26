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
        .target(name: "StickKit"),
        // Exercise definitions, IK and body proportions. Mac-side only, never shipped.
        .target(name: "StickAuthoring", dependencies: ["StickKit"]),
        // Writes .stk files from the definitions in StickAuthoring.
        .executableTarget(name: "stick-bake", dependencies: ["StickKit", "StickAuthoring"]),
        // Mac window that live-reloads definitions as you edit them.
        .executableTarget(name: "StickPreview", dependencies: ["StickKit", "StickAuthoring"]),
        // Headless renderer: contact sheet of every baked exercise, optional frame sequences.
        .executableTarget(name: "stick-snapshot", dependencies: ["StickKit", "StickAuthoring"]),
        .testTarget(name: "StickKitTests", dependencies: ["StickKit", "StickAuthoring"]),
    ]
)
